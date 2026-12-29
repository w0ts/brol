import Darwin
import Foundation
import Testing
@testable import MirrorKit

/// A line to somebody, whose calls wait, but not for ever.
private final class Line: Sendable {
    let file: Int32

    init(file: Int32) {
        self.file = file
        var most = timeval(tv_sec: 5, tv_usec: 0)
        setsockopt(file, SOL_SOCKET, SO_RCVTIMEO, &most, socklen_t(MemoryLayout<timeval>.size))
        var on: Int32 = 1
        setsockopt(file, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    }

    convenience init?(to address: Address) {
        self.init(file: socket(address.family, SOCK_STREAM, 0))
        var most: Int32 = 1
        setsockopt(file, IPPROTO_TCP, TCP_CONNECTIONTIMEOUT, &most, socklen_t(MemoryLayout<Int32>.size))
        guard address.use({ connect(file, $0, $1) }) == 0 else { return nil }
    }

    deinit { Darwin.close(file) }

    func say(_ data: Data) {
        var sent = 0
        while sent < data.count {
            let more = data.withUnsafeBytes { write(file, $0.baseAddress! + sent, data.count - sent) }
            guard more > 0 else { return }
            sent += more
        }
    }

    func say(_ text: String) { say(Data(text.utf8)) }
    func end() { shutdown(file, SHUT_WR) }

    /// `nil`: nothing for so long, or broken off.
    func hear(_ most: Int = 1 << 16) -> Data? {
        var room = [UInt8](repeating: 0, count: most)
        let count = read(file, &room, most)
        return count < 0 ? nil : Data(room.prefix(count))
    }

    func hearAll() -> Data {
        var all = Data()
        while let more = hear(), !more.isEmpty { all += more }
        return all
    }
}

/// Where the door leads.
private final class Host: Sendable {
    let file: Int32
    let port: UInt16

    init() {
        let door = socket(AF_INET, SOCK_STREAM, 0)
        _ = Address.four(any: false, 0).use { bind(door, $0, $1) }
        listen(door, 64)
        (file, port) = (door, Address.ofOurs(door)!.port)
    }

    deinit { close(file) }

    func guest() -> Line { Line(file: accept(file, nil, nil)) }
    var hasGuest: Bool {
        var one = pollfd(fd: file, events: Int16(POLLIN), revents: 0)
        return poll(&one, 1, 300) == 1
    }
}

/// This Mac's own addresses that others in the network use.
private var outside: [Address] {
    var first: UnsafeMutablePointer<ifaddrs>?
    guard getifaddrs(&first) == 0 else { return [] }
    defer { freeifaddrs(first) }
    return sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { one in
        guard let one, let address = one.pointee.ifa_addr, address.pointee.sa_family == AF_INET || address.pointee.sa_family == AF_INET6 else { return nil }
        let found = Address(of: address)
        return found.isLoopback ? nil : found
    }
}

@Test func bothWaysAndToTheEnd() throws {
    let host = Host(), door = LocalDoor(port: 0, to: host.port)
    try door.open()
    for address in [Address.four(any: false, door.openPort), .six(any: false, door.openPort)] {
        let mine = try #require(Line(to: address)), theirs = host.guest()
        mine.say("GET / HTTP/1.1")
        #expect(theirs.hear() == Data("GET / HTTP/1.1".utf8))
        mine.end()
        #expect(theirs.hear() == Data())
        // the other side still speaks
        let large = Data((0..<3_000_000).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        Thread.detachNewThread { theirs.say(large); theirs.end() }
        #expect(mine.hearAll() == large)
    }
}

@Test func whoGoesIsNotWaitedFor() throws {
    let host = Host(), door = LocalDoor(port: 0, to: host.port)
    try door.open()
    var mine = Line(to: .four(any: false, door.openPort))
    let theirs = host.guest()
    mine?.say("x")
    #expect(theirs.hear() == Data("x".utf8))
    mine = nil
    #expect(theirs.hear() == Data())
    // and with nobody behind the door it is shut at once
    let nobody = LocalDoor(port: 0, to: 9)
    try nobody.open()
    let lost = try #require(Line(to: .four(any: false, nobody.openPort)))
    #expect((lost.hear() ?? Data()).isEmpty)
}

@Test func onlyThisMacComesIn() throws {
    let host = Host(), door = LocalDoor(port: 0, to: host.port)
    try door.open()
    let all = outside
    for address in all {
        // refused, or shut before anything of it went on
        if let line = Line(to: address.with(port: door.openPort)) { #expect((line.hear() ?? Data()).isEmpty) }
        #expect(!host.hasGuest)
    }
    #expect(Line(to: .four(any: false, door.openPort)) != nil && host.hasGuest)
}

@Test func whatStandsForLoopbackIsNone() {
    #expect(Address.four(any: false, 1).isLoopback && Address.six(any: false, 1).isLoopback)
    #expect(!Address.four(any: true, 1).isLoopback && !Address.six(any: true, 1).isLoopback)
    #expect(!Address.six("::ffff:127.0.0.1").isLoopback && !Address.six("::127.0.0.1").isLoopback && !Address.six("fe80::1").isLoopback)
}

@Test func aPortIsNeverShared() throws {
    let host = Host()
    #expect(throws: LocalDoor.Failure.taken) { try LocalDoor(port: host.port, to: 9).open() }
    let first = LocalDoor(port: 0, to: 9)
    try first.open()
    try first.open()
    let second = LocalDoor(port: first.openPort, to: 9)
    #expect(throws: LocalDoor.Failure.taken) { try second.open() }
    #expect(!second.isOpen)
}

@Test func notMoreThanSoMany() throws {
    let host = Host(), door = LocalDoor(port: 0, to: host.port)
    try door.open()
    let lines = (0..<LocalDoor.most).compactMap { _ in Line(to: .four(any: false, door.openPort)) }
    let guests = lines.map { _ in host.guest() }
    #expect(guests.count == LocalDoor.most)
    let more = try #require(Line(to: .four(any: false, door.openPort)))
    #expect((more.hear() ?? Data()).isEmpty && !host.hasGuest)
}

private extension Address {
    init(of address: UnsafePointer<sockaddr>) {
        self = address.pointee.sa_family == AF_INET ? .four(any: true, 0) : .six(any: true, 0)
        withUnsafeMutableBytes(of: &self) { $0.copyMemory(from: UnsafeRawBufferPointer(start: address, count: Int(address.pointee.sa_len))) }
    }

    func with(port: UInt16) -> Address {
        var out = self
        withUnsafeMutableBytes(of: &out) { $0.storeBytes(of: port.bigEndian, toByteOffset: 2, as: UInt16.self) }
        return out
    }

    static func six(_ text: String) -> Address {
        var out = six(any: true, 1)
        withUnsafeMutableBytes(of: &out) { _ = inet_pton(AF_INET6, text, $0.baseAddress! + 8) }
        return out
    }
}
