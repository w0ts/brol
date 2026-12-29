import AppKit
import Foundation
import Testing
@testable import MirrorKit

@Test func linesTellHowItGoes() {
    let lines = ["looking", "code\tAttic", "showing\twifi", "rate\t58", "news\twhatever"]
    let all = lines.reduce(into: [MirrorState.starting]) { $0.append($0.last!.after($1)) }
    let showing = MirrorState.showing(.wifi, rate: 58)
    #expect(all == [.starting, .looking, .code("Attic"), .showing(.wifi, rate: nil), showing, showing])
    #expect(showing.text == "Screen mirroring: Wi-Fi, 58 fps" && showing.isShowing)
    #expect(showing.after("ended") == .off)
    #expect(showing.after("failed\tThat\tis why") == .failed("That\tis why"))
    #expect(MirrorState.starting.after("rate\t58") == .starting)
    #expect(MirrorState.looking.after("several\tAttic\tBarn") == .several(["Attic", "Barn"]))
    #expect(!MirrorState.several(["Attic", "Barn"]).afterEnd().isRunning)
}

@Test func anEndWithoutAWordIsAFailure() {
    #expect(MirrorState.starting.afterEnd() == .failed("Screen mirroring interrupted"))
    #expect(MirrorState.failed("why").afterEnd() == .failed("why"))
    #expect(MirrorState.off.afterEnd() == .off)
}

@Test func anotherScreenIsNeverShownInPlaceOfTheChosenOne() throws {
    let screens = [Screen(number: 1, id: "a", name: "A"), Screen(number: 7, id: "b", name: "B")]
    #expect(try Launch.arguments(.automatic, chosen: nil, screens: screens) == ["--app"])
    #expect(try Launch.arguments(.cable, chosen: "b", screens: screens) == ["--app", "--cable", "--screen", "7"])
    #expect(try Launch.arguments(.wifi, goggles: "--new", chosen: nil, screens: screens) == ["--app", "--wifi", "--name", "--new"])
    #expect(throws: MirrorError.noScreen) { try Launch.arguments(.cable, chosen: "c", screens: screens) }
}

@Test func linesComeInPieces() {
    var lines = Lines()
    #expect(lines.add(Data("looki".utf8)).isEmpty)
    #expect(lines.add(Data("ng\nrate\t6".utf8)) == ["looking"])
    #expect(lines.add(Data("0\n\n".utf8)) == ["rate\t60", ""])
}

/// A made-up tg-mirror in a folder of its own.
@MainActor
func madeUpEngine(_ script: String, isAllowed: Bool = true, adb: URL? = URL(filePath: "/nowhere/adb")) throws -> MirrorEngine {
    let folder = FileManager.default.temporaryDirectory.appending(path: "mirror-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let program = folder.appending(path: "tg-mirror")
    try "#!/bin/sh\n\(script)\n".write(to: program, atomically: true, encoding: .utf8)
    try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
    let choices = MirrorChoices(defaults: try #require(UserDefaults(suiteName: folder.lastPathComponent)))
    return try #require(MirrorEngine(program, adb: Adb(adb), choices: choices, isAllowed: { isAllowed }))
}

@MainActor
private func wait(_ engine: MirrorEngine, for wanted: MirrorState) async throws {
    for _ in 0..<200 where engine.state != wanted { try await Task.sleep(for: .milliseconds(20)) }
    #expect(engine.state == wanted)
}

@MainActor
@Test func itStartsTakesTheCodeAndStops() async throws {
    let engine = try madeUpEngine(#"printf 'code\tAttic\n'; read code; printf 'showing\tcable\nrate\t%s\n' "$code"; read more"#)
    engine.start(screens: [])
    try await wait(engine, for: .code("Attic"))
    engine.type(code: "1234")
    try await wait(engine, for: .showing(.cable, rate: 1234))
    engine.stop()
    #expect(engine.state == .off)
    // what the stopped one does now does not count
    try await Task.sleep(for: .milliseconds(200))
    #expect(engine.state == .off)
}

@MainActor
@Test func withoutTheRightNothingStarts() async throws {
    let engine = try madeUpEngine("echo looking; read more", isAllowed: false)
    engine.start(screens: [])
    #expect(engine.state == .failed("Screen recording permission missing"))
    let choices = engine.choices
    #expect(MirrorEngine(URL(filePath: "/nowhere/tg-mirror"), adb: Adb(nil), choices: choices) == nil)
}

@MainActor
@Test func itSaysWhyItEnded() async throws {
    let engine = try madeUpEngine(#"printf 'failed\tScreen mirroring already active\n'"#)
    engine.start(screens: [])
    try await wait(engine, for: .failed("Screen mirroring already active"))
}

@MainActor
@Test func theNextStartFindsTheOldOneGone() async throws {
    let engine = try madeUpEngine(#"mkdir "$0.lock" || { printf 'failed\tin use\n'; exit; }; trap 'rmdir "$0.lock"; exit' TERM; printf 'showing\tcable\n'; while :; do sleep 0.05; done"#)
    for _ in 0..<3 {
        engine.start(screens: [])
        try await wait(engine, for: .showing(.cable, rate: nil))
        let running = try #require(engine.mirror)
        engine.stop()
        #expect(!running.isRunning)
    }
}

@MainActor
@Test func aCodeForOneThatIsGoneDoesNoHarm() async throws {
    let helper = try HelperProcess(URL(filePath: "/usr/bin/true"), [], line: { _ in }, ended: {})
    for _ in 0..<200 where helper.isRunning { try await Task.sleep(for: .milliseconds(20)) }
    #expect(!helper.isRunning)
    helper.write("1234")
}

@MainActor
@Test func ofSeveralGogglesTheUserChoosesOne() async throws {
    let engine = try madeUpEngine(#"case "$*" in *Barn*) printf 'showing\tcable\n'; read more;; *) printf 'several\tAttic\tBarn\n';; esac"#)
    engine.start(screens: [])
    try await wait(engine, for: .several(["Attic", "Barn"]))
    let list = MirrorMenu(engine).items().first { $0.title == "Goggles" }?.submenu?.items.map(\.title)
    #expect(list == ["Automatic", "", "Attic", "Barn"])
    engine.choices.goggles = "Barn"
    engine.start(screens: [])
    try await wait(engine, for: .showing(.cable, rate: nil))
    engine.forgetGoggles()
    #expect(engine.choices.goggles == nil && engine.found.isEmpty)
}

@MainActor
@Test func whyItDidNotStartIsAboutNow() async throws {
    let engine = try madeUpEngine(#"""
    case "$*" in *--look*) [ -e "$0.fine" ] && echo ended || printf 'away\tGoggles not responding\n';; *) printf 'away\tSoftware not running on goggles\n';; esac
    """#)
    engine.start(screens: [])
    try await wait(engine, for: .away("Software not running on goggles"))
    #expect(!engine.state.isRunning && engine.state.text == "Software not running on goggles")
    // the menu opens
    engine.lookAgain()
    try await wait(engine, for: .away("Goggles not responding"))
    // they come back
    try "".write(to: engine.program.appendingPathExtension("fine"), atomically: true, encoding: .utf8)
    try await Task.sleep(for: .milliseconds(100))
    engine.gogglesCame()
    try await wait(engine, for: .off)
}

@MainActor
@Test func aReasonThatNothingCanLookAtGrowsOld() async throws {
    let engine = try madeUpEngine(#"printf 'failed\tVideo stream error: x\n'"#)
    engine.start(screens: [])
    try await wait(engine, for: .failed("Video stream error: x"))
    engine.lookAgain()
    #expect(engine.state == .failed("Video stream error: x"))
    engine.keepsReason = .zero
    engine.lookAgain()
    #expect(engine.state == .off)
}

@MainActor
@Test func theHelperIsToldWhichAdb() async throws {
    for (adb, said) in [(URL(filePath: "/bin/ls"), "/bin/ls"), (URL(filePath: "/nowhere/adb"), "")] {
        let engine = try madeUpEngine(#"printf 'failed\t<%s>\n' "$TG_MIRROR_ADB""#, adb: adb)
        engine.start(screens: [])
        try await wait(engine, for: .failed("<\(said)>"))
    }
}

/// It fails while the user looks for the code: the window goes, the reason stays, and until then everything of it arrives.
@MainActor
@Test func theQuestionForTheCodeStopsNothing() async throws {
    let engine = try madeUpEngine(#"printf 'code\tAttic\n'; until [ -e "$0.go" ]; do sleep 0.02; done; printf 'failed\tGoggles not responding\n'"#)
    let menu = MirrorMenu(engine)
    var asked: [Question] = []
    menu.present = { asked.append($0) }
    engine.onChange = { _ in menu.update() }
    engine.start(screens: [])
    try await wait(engine, for: .code("Attic"))
    menu.update()
    #expect(asked.count == 1 && menu.isAskingForCode)
    try "".write(to: engine.program.appendingPathExtension("go"), atomically: true, encoding: .utf8)
    try await wait(engine, for: .failed("Goggles not responding"))
    #expect(!menu.isAskingForCode)
    // the button of a window that is gone does nothing any more
    asked[0].alert.buttons[1].performClick(nil)
    #expect(engine.state == .failed("Goggles not responding"))
}

@MainActor
@Test func theCodeIsTypedOrNot() async throws {
    for (button, wanted) in [(0, MirrorState.showing(.wifi, rate: 1234)), (1, .off)] {
        let engine = try madeUpEngine(#"printf 'code\tAttic\n'; read code; printf 'showing\twifi\nrate\t%s\n' "$code"; read more"#)
        let menu = MirrorMenu(engine)
        menu.present = { question in
            (question.alert.accessoryView as? NSTextField)?.stringValue = " 1234 "
            question.alert.buttons[button].performClick(nil)
        }
        engine.onChange = { _ in menu.update() }
        engine.start(screens: [])
        try await wait(engine, for: wanted)
        engine.stop()
    }
}

/// More of them than Swift has threads
@MainActor
@Test(.timeLimit(.minutes(1))) func quietHelpersKeepNobody() async throws {
    let count = ProcessInfo.processInfo.activeProcessorCount * 2
    var ends = 0
    let helpers = try (0..<count).map { _ in
        try HelperProcess(URL(filePath: "/bin/cat"), [], line: { _ in }, ended: { ends += 1 })
    }
    #expect(await Task.detached { true }.value)
    helpers.forEach { $0.stop() }
    while ends < count { try await Task.sleep(for: .milliseconds(20)) }
}

/// The page over USB can change right after the code was typed.
@MainActor
@Test func theCodeIsAskedForOnce() async throws {
    let engine = try madeUpEngine(#"printf 'code\tAttic\n'; read code; read more"#)
    let menu = MirrorMenu(engine)
    var asked: [Question] = []
    menu.present = { asked.append($0) }
    engine.start(screens: [])
    try await wait(engine, for: .code("Attic"))
    menu.update()
    (asked[0].alert.accessoryView as? NSTextField)?.stringValue = "1234"
    asked[0].alert.buttons[0].performClick(nil)
    menu.update()
    #expect(asked.count == 1 && engine.state == .code("Attic"))
    engine.stop()
    menu.update()
}

@Test func choicesOfTheAppBeforeAreTakenOverOnce() throws {
    let (old, new) = ("mirror-old-\(UUID().uuidString)", "mirror-new-\(UUID().uuidString)")
    let (was, defaults) = (try #require(UserDefaults(suiteName: old)), try #require(UserDefaults(suiteName: new)))
    defer { was.removePersistentDomain(forName: old); defaults.removePersistentDomain(forName: new) }
    let before = MirrorChoices(defaults: was), now = MirrorChoices(defaults: defaults)
    (before.connection, before.screen, before.goggles) = (.cable, "a", "Attic")
    now.connection = .wifi
    now.takeOver(from: old)
    #expect(now.connection == .wifi && now.screen == "a" && now.goggles == "Attic")
    now.goggles = nil
    now.takeOver(from: old)
    #expect(now.goggles == nil)
}
