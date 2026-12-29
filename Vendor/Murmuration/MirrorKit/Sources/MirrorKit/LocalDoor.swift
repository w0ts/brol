import Darwin
import Foundation
import os

/// A port of this Mac that only this Mac reaches, and what comes there goes on, unread, to another port of this Mac.
///
/// A port below 1024 is only given to a program without the system's rights when it asks for all addresses. So it asks for all, but of
/// `lo0` alone, the interface that has no cable and no radio. And whoever is not at a loopback address is sent away.
final class LocalDoor: Sendable {
    enum Failure: Error, Equatable {
        /// Somebody listens there, or has it.
        case taken
        case refused(Int32)
    }

    /// More than browsers open at once.
    static let most = 64
    private static let piece = 256 * 1024
    private let port: UInt16
    private let target: UInt16
    private let now = OSAllocatedUnfairLock(initialState: Now())

    private struct Now {
        var doors: [DispatchSourceRead] = []
        /// The one that it got, when any would do.
        var port: UInt16 = 0
        var lines = 0
    }

    /// `port`: 0 for any free one. `target`: at 127.0.0.1.
    init(port: UInt16, to target: UInt16) {
        (self.port, self.target) = (port, target)
    }

    deinit { close() }

    var isOpen: Bool { now.withLock { !$0.doors.isEmpty } }
    var openPort: UInt16 { now.withLock { $0.port } }

    /// Never waits longer than a moment. Nothing happens when it is open already.
    func open() throws(Failure) {
        guard !isOpen else { return }
        let four = Address.four(any: true, port), six = Address.six(any: true, port)
        // with a more exact address another program would get what comes, and nobody would tell us
        if port != 0, Self.isSomebody(at: .four(any: false, port)) || Self.isSomebody(at: .six(any: false, port)) { throw .taken }
        let first = try Self.listen(at: four)
        let mine = Address.ofOurs(first)?.port ?? port
        // browsers ask there first, and come to the other one when nobody is there
        let second = try? Self.listen(at: port == 0 ? .six(any: true, mine) : six)
        let doors = [first, second].compactMap(\.self).map(source)
        now.withLock { ($0.doors, $0.port) = (doors, mine) }
        doors.forEach { $0.resume() }
    }

    /// Nobody new comes in. Who is in stays until one side ends.
    func close() {
        let doors = now.withLock { now in
            defer { now.doors = [] }
            return now.doors
        }
        doors.forEach { $0.cancel() }
    }

    private func source(_ door: Int32) -> DispatchSourceRead {
        let source = DispatchSource.makeReadSource(fileDescriptor: door, queue: .global(qos: .userInitiated))
        source.setEventHandler { [weak self] in self?.greet(door) }
        source.setCancelHandler { Darwin.close(door) }
        return source
    }

    private func greet(_ door: Int32) {
        while true {
            let guest = accept(door, nil, nil)
            guard guest >= 0 else { return }
            guard Address.ofPeer(guest)?.isLoopback == true, Address.ofOurs(guest)?.isLoopback == true, comesIn() else {
                Darwin.close(guest)
                continue
            }
            Thread.detachNewThread { [self] in
                lead(guest)
                now.withLock { $0.lines -= 1 }
            }
        }
    }

    private func comesIn() -> Bool {
        now.withLock { now in
            guard now.lines < Self.most else { return false }
            now.lines += 1
            return true
        }
    }

    /// Until both sides have ended.
    private func lead(_ guest: Int32) {
        defer { Darwin.close(guest) }
        let host = socket(AF_INET, SOCK_STREAM, 0)
        guard host >= 0 else { return }
        defer { Darwin.close(host) }
        [guest, host].forEach(Self.prepare)
        guard Address.four(any: false, target).use({ Darwin.connect(host, $0, $1) }) == 0 else { return }
        let back = DispatchSemaphore(value: 0)
        Thread.detachNewThread {
            Self.carry(from: host, to: guest)
            back.signal()
        }
        Self.carry(from: guest, to: host)
        back.wait()
    }

    private static func prepare(_ line: Int32) {
        // what is accepted takes over that the door never waits
        _ = fcntl(line, F_SETFL, fcntl(line, F_GETFL) & ~O_NONBLOCK)
        _ = fcntl(line, F_SETFD, FD_CLOEXEC)
        set(line, SOL_SOCKET, SO_NOSIGPIPE, 1)
        set(line, IPPROTO_TCP, TCP_NODELAY, 1)
    }

    /// The end of one side is said to the other one. When that takes nothing any more, both end.
    private static func carry(from: Int32, to: Int32) {
        let room = UnsafeMutableRawBufferPointer.allocate(byteCount: piece, alignment: 16)
        defer { room.deallocate() }
        while let count = whole({ read(from, room.baseAddress, room.count) }), count > 0 {
            var sent = 0
            while sent < count {
                guard let more = whole({ write(to, room.baseAddress! + sent, count - sent) }) else {
                    shutdown(from, SHUT_RDWR)
                    shutdown(to, SHUT_RDWR)
                    return
                }
                sent += more
            }
        }
        shutdown(to, SHUT_WR)
    }

    /// `nil`: an error. A signal in between is none.
    private static func whole(_ call: () -> Int) -> Int? {
        while true {
            let count = call()
            if count >= 0 { return count }
            if errno != EINTR { return nil }
        }
    }

    @discardableResult
    private static func set(_ line: Int32, _ level: Int32, _ name: Int32, _ value: UInt32) -> Bool {
        var value = value
        return setsockopt(line, level, name, &value, socklen_t(MemoryLayout<UInt32>.size)) == 0
    }

    private static func listen(at address: Address) throws(Failure) -> Int32 {
        let door = socket(address.family, SOCK_STREAM, 0)
        guard door >= 0 else { throw .refused(errno) }
        let lo = if_nametoindex("lo0")
        let isSix = address.family == AF_INET6
        // connections that just ended do not keep it from us
        let isBound = lo != 0 && set(door, SOL_SOCKET, SO_REUSEADDR, 1)
            && (isSix ? set(door, IPPROTO_IPV6, IPV6_V6ONLY, 1) && set(door, IPPROTO_IPV6, IPV6_BOUND_IF, lo) : set(door, IPPROTO_IP, IP_BOUND_IF, lo))
            && address.use { bind(door, $0, $1) } == 0
            && Darwin.listen(door, 64) == 0
            && fcntl(door, F_SETFL, O_NONBLOCK) == 0 && fcntl(door, F_SETFD, FD_CLOEXEC) == 0
        guard isBound else {
            let why = errno
            Darwin.close(door)
            throw why == EADDRINUSE ? .taken : .refused(why)
        }
        return door
    }

    /// In doubt somebody is.
    private static func isSomebody(at address: Address) -> Bool {
        let line = socket(address.family, SOCK_STREAM, 0)
        guard line >= 0 else { return true }
        defer { Darwin.close(line) }
        _ = fcntl(line, F_SETFL, O_NONBLOCK)
        if address.use({ connect(line, $0, $1) }) == 0 { return true }
        guard errno == EINPROGRESS else { return errno != ECONNREFUSED && errno != EADDRNOTAVAIL }
        var one = pollfd(fd: line, events: Int16(POLLOUT), revents: 0)
        guard poll(&one, 1, 200) == 1 else { return true }
        var (why, size) = (Int32(0), socklen_t(MemoryLayout<Int32>.size))
        getsockopt(line, SOL_SOCKET, SO_ERROR, &why, &size)
        return why != ECONNREFUSED
    }
}

/// IPv4 or IPv6, and a port.
struct Address {
    private var storage = sockaddr_storage()

    var family: Int32 { Int32(storage.ss_family) }

    static func four(any: Bool, _ port: UInt16) -> Address {
        var out = sockaddr_in()
        out.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        out.sin_family = sa_family_t(AF_INET)
        out.sin_port = port.bigEndian
        out.sin_addr.s_addr = (any ? INADDR_ANY : INADDR_LOOPBACK).bigEndian
        return Address(out)
    }

    static func six(any: Bool, _ port: UInt16) -> Address {
        var out = sockaddr_in6()
        out.sin6_len = UInt8(MemoryLayout<sockaddr_in6>.size)
        out.sin6_family = sa_family_t(AF_INET6)
        out.sin6_port = port.bigEndian
        out.sin6_addr = any ? in6addr_any : in6addr_loopback
        return Address(out)
    }

    private init(_ from: some Any) {
        withUnsafeBytes(of: from) { bytes in withUnsafeMutableBytes(of: &storage) { $0.copyMemory(from: bytes) } }
    }

    private init?(_ line: Int32, _ ask: (Int32, UnsafeMutablePointer<sockaddr>, UnsafeMutablePointer<socklen_t>) -> Int32) {
        var size = socklen_t(MemoryLayout<sockaddr_storage>.size)
        let done = withUnsafeMutablePointer(to: &storage) { all in
            all.withMemoryRebound(to: sockaddr.self, capacity: 1) { ask(line, $0, &size) }
        }
        guard done == 0, size > 0 else { return nil }
    }

    static func ofPeer(_ line: Int32) -> Address? { Address(line, getpeername) }
    static func ofOurs(_ line: Int32) -> Address? { Address(line, getsockname) }

    func use<T>(_ what: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
        withUnsafePointer(to: storage) { all in
            all.withMemoryRebound(to: sockaddr.self, capacity: 1) { what($0, socklen_t(storage.ss_len)) }
        }
    }

    var port: UInt16 {
        // at the same place in both
        withUnsafeBytes(of: storage) { UInt16(bigEndian: $0.loadUnaligned(fromByteOffset: 2, as: UInt16.self)) }
    }

    /// 127.x.x.x or ::1, and nothing that only stands for one.
    var isLoopback: Bool {
        withUnsafeBytes(of: storage) { bytes in
            switch family {
            case AF_INET: bytes[4] == 127
            case AF_INET6: bytes[8..<24].elementsEqual([UInt8](repeating: 0, count: 15) + [1])
            default: false
            }
        }
    }
}
