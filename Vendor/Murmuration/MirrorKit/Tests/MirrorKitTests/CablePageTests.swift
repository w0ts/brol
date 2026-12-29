import AppKit
import Foundation
import Testing
@testable import MirrorKit

@Test func listsComeInPieces() throws {
    var lists = DeviceLists()
    let one = "MADEUP1 device usb:1-1 product:x\n"
    let all = Data(("0000" + String(format: "%04x", one.utf8.count) + one).utf8)
    #expect(try lists.add(all.prefix(2)).isEmpty)
    #expect(try lists.add(all.dropFirst(2).prefix(20)) == [""])
    #expect(try lists.add(all.dropFirst(22)) == [one])
}

@Test func onlyOverTheCableAndOnlyWhoLetsUsIn() {
    let list = "A device usb:1-1 product:x\nB unauthorized usb:1-2\nC offline usb:1-3\n192.168.1.7:5555 device product:x\nD\tdevice usb:2\n"
    #expect(DeviceLists.onCable(list) == ["A", "D"])
}

/// A made-up adb and curl, whose folder says what is plugged in and who has the port.
struct Desk {
    let folder: URL

    init() throws {
        folder = FileManager.default.temporaryDirectory.appending(path: "cable-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try plug([])
        try script("adb", #"""
        case "$*" in
          track-devices*) echo >>"$d/starts"; g=$(cat "$d/garbage" 2>/dev/null) && { printf %s "$g"; exec sleep 30; }; last=none; while [ -e "$d" ]; do now=$(cat "$d/list"); [ "$now" = "$last" ] || { [ -z "$now" ] && printf 0000 || printf '%04x%s\n' $((${#now} + 1)) "$now"; last=$now; }; [ -e "$d/odd" ] && { rm "$d/odd"; printf zzzz; exec sleep 30; }; [ -e "$d/kill" ] && { rm "$d/kill"; exit; }; sleep 0.02; done ;;
          *shell*) [ -e "$d/hangs" ] && exec sleep 30; [ -e "$d/slow" ] && { : >"$d/looking"; sleep 0.2; }; case "$2" in phone*) exit 1;; esac; [ ! -e "$d/early" ] ;;
          "forward --list") cat "$d/forward" 2>/dev/null; true ;;
          "forward --remove "*) [ -e "$d/hangs" ] && exec sleep 30; echo "$*" >>"$d/log"; rm -f "$d/forward" ;;
          *forward*) echo "$*" >>"$d/log"; [ -e "$d/busy" ] && { echo "adb: error: cannot bind listener: Address already in use"; exit 1; }; echo "$2 $4 $5" >"$d/forward" ;;
        esac
        """#)
        try script("lsof", #"if [ -e "$d/seen" ]; then cat "$d/seen"; exit "$(cat "$d/code" 2>/dev/null || echo 0)"; fi; [ -e "$d/wide" ] && echo 'n*:7333' || echo n127.0.0.1:7333"#)
        try script("curl", #"""
        [ -e "$d/other" ] && exit
        [ -e "$d/forward" ] || exit 7
        for one; do :; done
        case "$one" in *:7333/) [ -e "$d/on" ] && printf 200 ;; *) [ -e "$d/new" ] && printf 401 || printf 403 ;; esac
        """#)
    }

    private func script(_ name: String, _ text: String) throws {
        let file = folder.appending(path: name)
        try "#!/bin/bash\nd='\(folder.path)'\n\(text)\n".write(to: file, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: file.path)
    }

    func plug(_ names: [String]) throws {
        try names.map { "\($0) device usb:1-1" }.joined(separator: "\n").write(to: folder.appending(path: "list"), atomically: true, encoding: .utf8)
    }

    func put(_ name: String, _ text: String = "") throws { try text.write(to: folder.appending(path: name), atomically: true, encoding: .utf8) }
    func remove(_ name: String) throws { try FileManager.default.removeItem(at: folder.appending(path: name)) }
    var log: [String] {
        let text = try? String(contentsOf: folder.appending(path: "log"), encoding: .utf8)
        return (text ?? "").split(separator: "\n").map(String.init)
    }

    var starts: Int { (try? Data(contentsOf: folder.appending(path: "starts")).count) ?? 0 }

    /// `side`: not the real port, which may be in use on this Mac.
    @MainActor
    func page(door: LocalDoor? = LocalDoor(port: 0, to: 9), side: HeldPort = HeldPort(0, to: 9)) -> CablePage {
        let tool = { (name: String) in Tool([folder.appending(path: name).path]) }
        return CablePage(adb: Adb(folder.appending(path: "adb")), curl: tool("curl"), lsof: tool("lsof"), again: .milliseconds(50), door: door, side: side)
    }
}

@MainActor
func wait(_ page: CablePage, for wanted: CablePage.State) async throws {
    for _ in 0..<300 where page.state != wanted { try await Task.sleep(for: .milliseconds(20)) }
    #expect(page.state == wanted)
}

let set = "-s goggles1 forward tcp:7333 localfilesystem:/data/tinkerglass/run/airdrop/usb.sock"
/// Made by another program.
let theirs = "goggles1 tcp:7333 localfilesystem:/data/tinkerglass/run/airdrop/usb.sock\n"

@MainActor
@Test func theSameAddressAfterEveryReplug() async throws {
    let desk = try Desk()
    let page = desk.page()
    #expect(CablePage.address == "http://goggles.localhost:7333/")
    page.start()
    try desk.plug(["phone1", "goggles1"])
    try await wait(page, for: .ready)
    try desk.plug(["phone1"])
    try await wait(page, for: .noGoggles)
    // adb forgets it with the cable
    try desk.remove("forward")
    try desk.plug(["phone1", "goggles1"])
    try await wait(page, for: .ready)
    #expect(desk.log == [set, set])
    page.stop()
    #expect(desk.log.last == "forward --remove tcp:7333" && page.state == .noGoggles)
    try desk.remove("")
}

@MainActor
@Test func anotherAdbDoesNotEndIt() async throws {
    let desk = try Desk()
    let page = desk.page()
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    try desk.remove("forward")
    try desk.put("kill")
    for _ in 0..<300 where desk.log.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
    try await wait(page, for: .ready)
    #expect(desk.log == [set, set])
    page.stop()
    try desk.remove("")
}

@MainActor
@Test func aPortOfAnotherAppIsSaidAndLeftAlone() async throws {
    for who in ["other", "busy"] {
        let desk = try Desk()
        let page = desk.page()
        try desk.put(who)
        try desk.plug(["goggles1"])
        page.start()
        try await wait(page, for: .portTaken)
        #expect(desk.log == (who == "busy" ? [set] : []))
        page.stop()
        #expect(!desk.log.contains { $0.contains("--remove") })
        try desk.remove("")
    }
}

@MainActor
@Test func neverForTheWholeNetwork() async throws {
    let desk = try Desk()
    let page = desk.page()
    try desk.put("wide")
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .failed)
    #expect(desk.log == [set, "forward --remove tcp:7333"])
    page.stop()
    try desk.remove("")
}

@MainActor
@Test func theMenuOffersBothOnlyWhenTheyAreThere() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    let engine = try madeUpEngine("exit")
    let menu = MirrorMenu(engine, page: page)
    page.onChange = { menu.update() }
    let shown = NSMenu()
    shown.items = menu.items()
    let items = shown.items.suffix(2).compactMap { $0 as? MenuAction }
    #expect(items.map(\.title) == ["Web Page: No Goggles on USB", "Goggles Screen on Mac: No Goggles on USB"])
    #expect(items.allSatisfy { !$0.validateMenuItem($0) })
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    #expect(items.map(\.title) == ["Web Page", "Goggles Screen on Mac"] && items.allSatisfy { $0.validateMenuItem($0) })
    #expect(await page.whereItAnswers(.screen) == nil)
    try desk.put("on")
    #expect(await page.whereItAnswers(.screen) == "http://goggles.localhost:7333/screen")
    #expect(await page.whereItAnswers(.home) == "http://goggles.localhost:7333/")
    page.stop()
    #expect(MirrorMenu(engine).items().allSatisfy { !$0.title.hasPrefix("Web Page") && !$0.title.hasPrefix("Goggles Screen") })
    try desk.remove("")
}

@MainActor
@Test func withoutTheWayOfAnotherProgramItMakesItsOwn() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try "goggles1 tcp:7333 localfilesystem:/data/tinkerglass/run/airdrop/usb.sock\n".write(to: desk.folder.appending(path: "forward"), atomically: true, encoding: .utf8)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    // the other one is gone, and its way with it: the next look makes our own
    try desk.remove("forward")
    page.lookAgain()
    for _ in 0..<300 where desk.log.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
    try await wait(page, for: .ready)
    #expect(desk.log == [set])
    page.stop()
    // it was just being made: then it goes as soon as it is there
    for _ in 0..<300 where desk.log.count < 2 { try await Task.sleep(for: .milliseconds(20)) }
    #expect(desk.log.last == "forward --remove tcp:7333")
    try desk.remove("")
}

@MainActor
@Test func aWayOfAnotherProgramIsNotRemoved() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try "goggles1 tcp:7333 localfilesystem:/data/tinkerglass/run/airdrop/usb.sock\n".write(to: desk.folder.appending(path: "forward"), atomically: true, encoding: .utf8)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    page.stop()
    #expect(desk.log.isEmpty)
    try desk.remove("")
}

@MainActor
@Test func gogglesThatAreStillStartingAreLookedAtAgain() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try desk.put("early")
    try desk.plug(["goggles1"])
    page.start()
    try await Task.sleep(for: .milliseconds(200))
    #expect(page.state == .noGoggles)
    try desk.remove("early")
    try await wait(page, for: .ready)
    page.stop()
    try desk.remove("")
}

@MainActor
@Test func withoutAdb() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    let adb = desk.folder.appending(path: "adb"), away = desk.folder.appending(path: "adb.away")
    try FileManager.default.moveItem(at: adb, to: away)
    try desk.plug(["goggles1"])
    page.start()
    #expect(page.state == .noAdb && page.text(.screen) == "Goggles Screen on Mac: adb Not Installed")
    // it is installed now
    try FileManager.default.moveItem(at: away, to: adb)
    try await wait(page, for: .ready)
    page.stop()
    try desk.remove("")
}

@Test func whatHangsIsEnded() async {
    let begun = ContinuousClock.now
    #expect(Tool(["/bin/sleep"]).runAndWait(["30"], within: .milliseconds(200)).code == -1)
    #expect(Tool(["/bin/sh", "-c"]).runAndWait(["echo a; exit 3"]).code == 3)
    #expect(begun.duration(to: .now) < .seconds(5))
}

/// The app can still end.
@MainActor
@Test func anAdbThatHangsKeepsNobody() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    try desk.put("hangs")
    let begun = ContinuousClock.now
    page.stop()
    #expect(begun.duration(to: .now) < .seconds(4))
    try desk.remove("")
}

/// Goggles come while the menu opens: one look after the other, and none takes the way of the one before for a stranger's.
@MainActor
@Test func twoLooksAtOnce() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try desk.put("slow")
    var states: [CablePage.State] = []
    page.onChange = { states.append(page.state) }
    try desk.plug(["goggles1"])
    page.start()
    for _ in 0..<12 {
        page.lookAgain()
        try await Task.sleep(for: .milliseconds(60))
    }
    try await wait(page, for: .ready)
    #expect(desk.log == [set] && states == [.ready])
    page.stop()
    #expect(desk.log == [set, "forward --remove tcp:7333"])
    try desk.remove("")
}

/// The goggles' services start again: the way is still ours.
@MainActor
@Test func aShortTroubleDoesNotMakeItAStrangers() async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    try desk.put("early")
    page.lookAgain()
    try await wait(page, for: .noGoggles)
    try desk.remove("early")
    try await wait(page, for: .ready)
    page.stop()
    #expect(desk.log == [set, "forward --remove tcp:7333"])
    try desk.remove("")
}

@Test func onlyGooglesOwnAdbIsFound() throws {
    let desk = try Desk()
    let made = desk.folder.appending(path: "adb")
    #expect(!Adb.isGoogles(made) && !Adb.isGoogles(URL(filePath: "/bin/ls")))
    #expect(Adb(made).find() == made)
    #expect(Adb([made, URL(filePath: "/bin/ls")], isTrusted: { $0.path == "/bin/ls" }).find()?.path == "/bin/ls")
    #expect(Adb(URL(filePath: "/nowhere/adb")).find() == nil)
    try desk.remove("")
}

/// As an app makes it.
@MainActor
@Test func port80OnlyWhenTheAppWantsIt() throws {
    let desk = try Desk()
    let suite = "mirror-\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: suite))
    let host = MirrorHost(helpers: desk.folder, logSubsystem: "test", adb: URL(filePath: "/nowhere/adb"), defaults: defaults)
    #expect(!host.hasShortAddress)
    let all = GogglesMirror(host)
    // its folder has no helper
    #expect(all.engine == nil && all.menu == nil && all.runningPredecessor == nil)
    #expect(all.items().map(\.title) == ["App incomplete. Reinstallation required"])
    #expect(!all.page.hasShortAddress)
    defaults.removePersistentDomain(forName: suite)
    try desk.remove("")
}

@MainActor
@Test func theShortAddressIsOpenOnlyWithGoggles() async throws {
    let desk = try Desk()
    let door = LocalDoor(port: 0, to: 9)
    let page = desk.page(door: door)
    #expect(CablePage.shortAddress == "http://goggles.localhost/")
    page.start()
    #expect(!door.isOpen)
    try desk.plug(["goggles1"])
    try await wait(page, for: .ready)
    #expect(door.isOpen && page.isShort)
    // goggles with an older version know the long one only
    try desk.put("on")
    #expect(await page.whereItAnswers() == CablePage.address)
    try desk.put("new")
    #expect(await page.whereItAnswers() == CablePage.shortAddress)
    try desk.plug([])
    try await wait(page, for: .noGoggles)
    #expect(!door.isOpen && !page.isShort)
    try desk.plug(["goggles1"])
    try await wait(page, for: .ready)
    page.stop()
    #expect(!door.isOpen)
    try desk.remove("")
}

@MainActor
@Test func theShortPortOfAnotherApp() async throws {
    let other = LocalDoor(port: 0, to: 9)
    try other.open()
    let desk = try Desk()
    let page = desk.page(door: LocalDoor(port: other.openPort, to: 9))
    try desk.put("on")
    try desk.put("new")
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    #expect(!page.isShort && page.text() == "Web Page, Port 7333: Port 80 Used by Another App")
    #expect(await page.whereItAnswers() == CablePage.address)
    other.close()
    for _ in 0..<100 where !page.isShort { page.lookAgain(); try await Task.sleep(for: .milliseconds(20)) }
    #expect(page.isShort && page.text() == "Web Page")
    page.stop()
    try desk.remove("")
}
