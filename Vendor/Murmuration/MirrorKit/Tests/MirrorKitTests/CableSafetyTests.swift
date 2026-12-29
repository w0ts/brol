import Darwin
import Foundation
import LightweightCodeRequirements
import Testing
@testable import MirrorKit

/// Another program at [::1]. `nil`: it does not get the port.
private final class Stranger {
    let line: Int32
    let port: UInt16

    init?(_ wanted: UInt16, options: [Int32] = []) {
        let line = socket(AF_INET6, SOCK_STREAM, 0)
        self.line = line
        for option in options {
            var on: Int32 = 1
            setsockopt(line, SOL_SOCKET, option, &on, socklen_t(MemoryLayout<Int32>.size))
        }
        let isThere = Address.six(any: false, wanted).use { bind(line, $0, $1) } == 0 && listen(line, 4) == 0
        port = Address.ofOurs(line)?.port ?? 0
        if !isThere { return nil }
    }

    deinit { close(line) }
}

private let greedy = [[], [SO_REUSEADDR], [SO_REUSEPORT], [SO_REUSEADDR, SO_REUSEPORT]]

@MainActor
@Test func nobodyElseGetsTheIPv6SideWhileReady() async throws {
    let desk = try Desk()
    let side = HeldPort(0, to: 9)
    let page = desk.page(door: nil, side: side)
    page.start()
    #expect(side.port == nil)
    try desk.plug(["goggles1"])
    try await wait(page, for: .ready)
    let port = try #require(side.port)
    for options in greedy { #expect(Stranger(port, options: options) == nil) }
    try desk.plug([])
    try await wait(page, for: .noGoggles)
    #expect(side.port == nil)
    var isFree = false
    for _ in 0..<20 where !isFree {
        isFree = Stranger(port) != nil
        try await Task.sleep(for: .milliseconds(10))
    }
    #expect(isFree)
    try desk.plug(["goggles1"])
    try await wait(page, for: .ready)
    #expect(side.port != nil)
    page.stop()
    #expect(side.port == nil)
    try desk.remove("")
}

/// Also when the way is there already: it is not removed.
@MainActor
@Test(arguments: [false, true]) func aStrangerOnTheIPv6SideIsSaid(isMadeByAnother: Bool) async throws {
    let desk = try Desk()
    let stranger = try #require(Stranger(0))
    let page = desk.page(door: nil, side: HeldPort(stranger.port, to: 9))
    if isMadeByAnother { try desk.put("forward", theirs) }
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .portTaken)
    page.stop()
    #expect(desk.log.isEmpty)
    try desk.remove("")
}

/// The goggles go while they are looked at: what that look took is given back.
@MainActor
@Test func aLookThatIsLateKeepsNothing() async throws {
    let desk = try Desk()
    let side = HeldPort(0, to: 9)
    let page = desk.page(door: nil, side: side)
    try desk.put("slow")
    try desk.plug(["goggles1"])
    page.start()
    let looking = desk.folder.appending(path: "looking").path
    for _ in 0..<300 where !FileManager.default.fileExists(atPath: looking) { try await Task.sleep(for: .milliseconds(20)) }
    page.stop()
    // it goes on to its end, and takes back what it made
    for _ in 0..<300 where desk.log.count < 2 || side.port != nil { try await Task.sleep(for: .milliseconds(20)) }
    #expect(desk.log == [set, "forward --remove tcp:7333"])
    #expect(side.port == nil && page.state == .noGoggles)
    try desk.remove("")
}

/// A server at 127.0.0.1 that says `said` to each and then waits for the end of what comes.
private final class Server {
    let line = socket(AF_INET, SOCK_STREAM, 0)
    let port: UInt16

    init(says said: Data, waits: Bool = false) {
        let line = line
        let isThere = Address.four(any: false, 0).use { bind(line, $0, $1) } == 0 && listen(line, 64) == 0
        port = isThere ? Address.ofOurs(line)?.port ?? 0 : 0
        Thread.detachNewThread {
            while case let guest = accept(line, nil, nil), guest >= 0 {
                Thread.detachNewThread {
                    var on: Int32 = 1
                    setsockopt(guest, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
                    var (room, sent) = ([UInt8](repeating: 0, count: 4096), 0)
                    _ = read(guest, &room, room.count)
                    while sent < said.count, case let more = said.withUnsafeBytes({ write(guest, $0.baseAddress! + sent, said.count - sent) }), more > 0 {
                        sent += more
                    }
                    if waits { while read(guest, &room, room.count) > 0 {} }
                    close(guest)
                }
            }
        }
    }

    deinit {
        shutdown(line, SHUT_RDWR)
        close(line)
    }
}

private func visit(_ port: UInt16) -> Int32 {
    let line = socket(AF_INET6, SOCK_STREAM, 0)
    var longest = timeval(tv_sec: 5, tv_usec: 0)
    setsockopt(line, SOL_SOCKET, SO_RCVTIMEO, &longest, socklen_t(MemoryLayout<timeval>.size))
    #expect(Address.six(any: false, port).use { connect(line, $0, $1) } == 0)
    _ = write(line, "x", 1)
    return line
}

/// How many bytes until the end. `nil`: it did not end.
private func readAll(_ line: Int32) -> Int? {
    var (room, all) = ([UInt8](repeating: 0, count: 65536), 0)
    while true {
        let got = read(line, &room, room.count)
        if got == 0 || (got < 0 && errno == ECONNRESET) { return all }
        if got < 0 { return nil }
        all += got
    }
}

/// As Safari and curl come: at once, and the held side leads to the other one.
@MainActor
@Test func visitorsOfBothSidesComeToTheSame() async throws {
    let server = Server(says: Data("HTTP/1.1 200 OK\r\nContent-Length: 2\r\nConnection: close\r\n\r\nv4".utf8))
    let side = HeldPort(server.port, to: server.port)
    try await side.hold()
    try await side.hold()
    #expect(side.port == server.port)
    let plain = URLSessionConfiguration.ephemeral
    plain.connectionProxyDictionary = [:]
    let address = "http://goggles.localhost:\(server.port)/"
    let (data, _) = try await URLSession(configuration: plain).data(from: #require(URL(string: address)))
    #expect(String(decoding: data, as: UTF8.self) == "v4")
    let six = await Tool(["/usr/bin/curl", "-q", "--noproxy", "*", "-6"]).run(["-s", "-m", "4", "-w", " %{remote_ip}", address])
    #expect(six.said == "v4 ::1")
    #expect(await CablePage.curl.run(["-s", "-m", "4", "-w", " %{remote_ip}", address]).said == "v4 127.0.0.1")
    // connections that just ended are no hindrance
    side.release()
    try await side.hold()
    side.release()
}

@MainActor
@Test func muchComesThroughWhole() async throws {
    let server = Server(says: Data(repeating: 7, count: 20_000_000))
    let side = HeldPort(0, to: server.port)
    try await side.hold()
    let line = visit(try #require(side.port))
    defer { close(line) }
    // the end of one side is not the end of the other one
    shutdown(line, SHUT_WR)
    #expect(readAll(line) == 20_000_000)
}

@MainActor
@Test func aConnectionOnWhichNothingMovesEnds() async throws {
    let server = Server(says: Data("a".utf8), waits: true)
    let side = HeldPort(0, to: server.port, idle: .milliseconds(300))
    try await side.hold()
    let begun = ContinuousClock.now
    let line = visit(try #require(side.port))
    defer { close(line) }
    #expect(readAll(line) == 1)
    #expect(begun.duration(to: .now) >= .milliseconds(300))
}

@MainActor
@Test func notMoreThanSoManyAndAllGoWithIt() async throws {
    let server = Server(says: Data("a".utf8), waits: true)
    let side = HeldPort(0, to: server.port, most: 2)
    try await side.hold()
    let port = try #require(side.port)
    var byte: UInt8 = 0
    let lines = [visit(port), visit(port)]
    for line in lines { #expect(read(line, &byte, 1) == 1) }
    let third = visit(port)
    #expect(readAll(third) == 0)
    side.release()
    for line in lines { #expect(readAll(line) == 0) }
    (lines + [third]).forEach { close($0) }
}

/// The goggles do not answer for a moment, or `adb` says something strange: our way is still there, so its other side stays held.
@MainActor
@Test func heldAsLongAsOurWayIsThere() async throws {
    let desk = try Desk()
    let side = HeldPort(0, to: 9)
    let page = desk.page(door: nil, side: side)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    let port = side.port
    try desk.put("early")
    page.lookAgain()
    try await wait(page, for: .noGoggles)
    #expect(side.port == port && port != nil)
    try desk.remove("early")
    try await wait(page, for: .ready)
    let before = desk.starts
    try desk.put("odd")
    try await wait(page, for: .noGoggles)
    #expect(side.port == port)
    for _ in 0..<300 where desk.starts == before { try await Task.sleep(for: .milliseconds(20)) }
    try await wait(page, for: .ready)
    page.stop()
    #expect(side.port == nil && desk.log == [set, "forward --remove tcp:7333"])
    try desk.remove("")
}

/// Another program removed our way and has the port now: it is not ours to remove.
@MainActor
@Test func aWayThatIsGoneIsNotOursAnyMore() async throws {
    let desk = try Desk()
    let side = HeldPort(0, to: 9)
    let page = desk.page(door: nil, side: side)
    try desk.plug(["goggles1"])
    page.start()
    try await wait(page, for: .ready)
    try desk.put("other")
    try desk.remove("forward")
    page.lookAgain()
    try await wait(page, for: .portTaken)
    #expect(side.port == nil)
    page.stop()
    #expect(desk.log == [set])
    try desk.remove("")
}

/// `curl` takes -q only as its first word.
@Test func curlHasNoSettingsOfTheUser() {
    let words = CablePage.curl.words(["x"])
    #expect(words.program.path == "/usr/bin/curl" && words.arguments == ["-q", "-4", "--noproxy", "*", "x"])
}

@Test(arguments: ["-001", "+001", " 001", "0x01", "zzzz", "z", "00 1", "\u{0}\u{0}\u{0}\u{0}"]) func aLengthIsFourHexadecimalDigits(_ digits: String) {
    #expect(throws: DeviceLists.NoLength.self) {
        var lists = DeviceLists()
        _ = try lists.add(Data(digits.utf8))
    }
}

@Test func theLongestListIsRead() throws {
    var lists = DeviceLists()
    let long = String(repeating: "x", count: 0xffff)
    #expect(try lists.add(Data("FFFF\(long)0000".utf8)) == [long, ""])
}

@MainActor
@Test(arguments: ["-001", "no list at all"]) func whatIsNoListStartsItAgain(_ said: String) async throws {
    let desk = try Desk()
    let page = desk.page(door: nil)
    try desk.put("garbage", said)
    try desk.plug(["goggles1"])
    let begun = ContinuousClock.now
    page.start()
    for _ in 0..<300 where desk.starts < 3 { try await Task.sleep(for: .milliseconds(20)) }
    // never without the pause in between
    #expect(desk.starts >= 3 && begun.duration(to: .now) >= .milliseconds(100))
    #expect(page.state == .noGoggles)
    try desk.remove("garbage")
    try await wait(page, for: .ready)
    page.stop()
    try desk.remove("")
}

/// `lsof` failed, saw nobody, or saw somebody else too.
@MainActor
@Test(arguments: [("", 1), ("", 0), ("n127.0.0.1:7333\n", 1), ("n[::1]:7333\n", 0), ("n[::]:7333\nn127.0.0.1:7333\n", 0), ("p1\nf3\nn127.0.0.1:7333\np2\nf3\nn*:7333\n", 0)])
func withoutProofItIsNotSafe(_ seen: String, _ code: Int) async throws {
    for isMadeByAnother in [false, true] {
        let desk = try Desk()
        let page = desk.page(door: nil)
        try desk.put("code", "\(code)")
        try desk.put("seen", seen)
        if isMadeByAnother { try desk.put("forward", theirs) }
        try desk.plug(["goggles1"])
        page.start()
        try await wait(page, for: .failed)
        #expect(desk.log == (isMadeByAnother ? [] : [set, "forward --remove tcp:7333"]))
        page.stop()
        try desk.remove("")
    }
}

private let installed = Adb(nil).find()
private let sibling = installed?.deletingLastPathComponent().appending(path: "fastboot")

/// Where Google's are installed.
@Test(.enabled(if: installed != nil)) func googlesAdbIsTakenAndStarted() throws {
    let tool = try #require(Adb(nil).tool)
    // says that and ends, without the server
    let answer = tool.runAndWait(["version"])
    #expect(answer.code == 0 && answer.said.hasPrefix("Android Debug Bridge"))
}

@Test(.enabled(if: sibling.map { FileManager.default.isExecutableFile(atPath: $0.path) } == true))
func anotherProgramOfGooglesIsNotAdb() throws {
    let file = try #require(sibling)
    #expect(!Adb.isGoogles(file))
    let only = try #require(Adb.onlyGoogles)
    #expect(Tool([file.path], only: only).runAndWait(["--version"]).code == SIGKILL)
}

/// The file is another one between the look and the start.
@Test func macOSDoesNotStartAnotherOne() throws {
    let only = try #require(Adb.onlyGoogles)
    let desk = try Desk()
    let adb = Adb([desk.folder.appending(path: "adb")], isTrusted: { _ in true }, only: only)
    #expect(try #require(adb.tool).runAndWait(["track-devices"], within: .seconds(5)).code == SIGKILL)
    #expect(desk.starts == 0)
    #expect(Tool(["/bin/echo"], only: only).runAndWait(["ran"]).said.isEmpty)
    try desk.remove("")
}
