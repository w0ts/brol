import Foundation
import Testing
@testable import Murmuration

@Suite struct MurmurationStateTests {
    @Test func linesTellHowItGoes() {
        let lines = ["looking", "code\tAttic", "showing\twifi", "rate\t58", "news\twhatever"]
        let all = lines.reduce(into: [MurmurationState.starting]) { $0.append($0.last!.after($1)) }
        let showing = MurmurationState.showing(.wifi, rate: 58)
        #expect(all == [.starting, .looking, .code("Attic"), .showing(.wifi, rate: nil), showing, showing])
        #expect(showing.isShowing && showing.text == "Screen mirroring: Wi-Fi, 58 fps")
        #expect(showing.after("ended") == .off)
        #expect(MurmurationState.looking.after("several\tAttic\tBarn") == .several(["Attic", "Barn"]))
        #expect(showing.after("failed\twhy") == .failed("why"))
    }

    @Test func anEndWithoutAWordIsAFailure() {
        #expect(MurmurationState.starting.afterEnd() == .failed("Screen mirroring interrupted"))
        #expect(MurmurationState.off.afterEnd() == .off)
    }

    @Test func anotherScreenIsNeverShownInPlaceOfTheChosenOne() {
        let screens = [MurmurationScreen(number: 7, id: "b", name: "B")]
        #expect(MurmurationChoices().arguments(screens: screens) == ["--app"])
        #expect(MurmurationChoices(connection: .cable, screen: "b").arguments(screens: screens) == ["--app", "--cable", "--screen", "7"])
        #expect(MurmurationChoices(goggles: "--new").arguments(screens: screens) == ["--app", "--name", "--new"])
        #expect(MurmurationChoices(screen: "c").arguments(screens: screens) == nil)
    }

    @Test func choicesAreKept() throws {
        let name = "goggles-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(MurmurationChoices.load(from: defaults) == MurmurationChoices())
        let chosen = MurmurationChoices(connection: .wifi, screen: "b", goggles: "Barn")
        chosen.save(to: defaults)
        #expect(MurmurationChoices.load(from: defaults) == chosen)
    }
}

@MainActor
@Suite struct MurmurationMirrorTests {
    /// A made-up program in a folder of its own.
    private func mirror(_ script: String, verify: @escaping () throws -> Void = {}) throws -> MurmurationMirror {
        let folder = FileManager.default.temporaryDirectory.appending(path: "goggles-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let program = folder.appending(path: "mirror")
        try "#!/bin/sh\n\(script)\n".write(to: program, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: program.path)
        return MurmurationMirror(program, verify: verify)
    }

    private func wait(_ mirror: MurmurationMirror, for wanted: MurmurationState) async throws {
        for _ in 0..<200 where mirror.state != wanted { try await Task.sleep(for: .milliseconds(20)) }
        #expect(mirror.state == wanted)
    }

    @Test func itStartsTakesTheCodeAndStops() async throws {
        let mirror = try mirror(#"printf 'code\tAttic\n'; read code; printf 'showing\tcable\nrate\t%s\n' "$code"; read more"#)
        mirror.start(MurmurationChoices(), screens: [])
        try await wait(mirror, for: .code("Attic"))
        mirror.type(code: "1234")
        try await wait(mirror, for: .showing(.cable, rate: 1234))
        mirror.stop()
        // What the stopped one still says does not count.
        try await Task.sleep(for: .milliseconds(200))
        #expect(mirror.state == .off)
    }

    @Test func itSaysThatTheGogglesAreInUse() async throws {
        let mirror = try mirror(#"printf 'failed\tin use\n'"#)
        mirror.start(MurmurationChoices(), screens: [])
        try await wait(mirror, for: .failed("in use"))
    }

    @Test func nothingRunsWhenTheAppIsNotTheRightOne() throws {
        let mirror = try mirror("printf 'looking\\n'") { throw MurmurationApp.Failure(errorDescription: "changed") }
        mirror.start(MurmurationChoices(), screens: [])
        #expect(mirror.state == .failed("changed"))
    }

    @Test func aCodeForAProgramThatIsGoneDoesNoHarm() async throws {
        let program = try MurmurationProcess(URL(filePath: "/usr/bin/true"), []) { _ in } ended: {}
        for _ in 0..<200 where program.isRunning { try await Task.sleep(for: .milliseconds(20)) }
        #expect(!program.isRunning)
        program.write("1234")
    }
}

@MainActor
@Suite struct MurmurationSettingsTests {
    @Test func menuAndPaneShareTheChoices() throws {
        let name = "murmuration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let module = MurmurationModule(defaults: defaults)
        module.choose(MurmurationChoices(goggles: "Barn"))
        #expect(module.settings.choices.goggles == "Barn")
        // Off: nothing can be forgotten, so nothing is.
        module.forgetGoggles()
        #expect(!module.settings.canForget)
        #expect(MurmurationChoices.load(from: defaults).goggles == "Barn")
    }
}
