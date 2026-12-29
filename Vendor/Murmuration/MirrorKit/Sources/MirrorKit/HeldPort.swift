import Darwin
import Foundation
import os

/// The IPv6 side of a port of this Mac, `[::1]`, held so that no other program can have it. What comes there goes on, unread, to the same
/// port at 127.0.0.1.
///
/// Only to hold it is not enough: macOS does not answer at a port that is bound and does not listen, and each new connection of a browser
/// would wait a quarter of a second for the other side. The goggles' page makes one for each press of a key.
@MainActor
final class HeldPort {
    enum Failure: Error, Equatable {
        case taken
        case refused(Int32)
    }

    private let wanted: UInt16
    private let target: UInt16
    private let idle: Duration
    private let most: Int
    private var door: (source: DispatchSourceRead, port: UInt16, relay: Relay, isClosed: DispatchSemaphore)?

    /// `port`: 0 for any free one. `target`: at 127.0.0.1. `idle`: a connection on which nothing moves ends; the goggles end theirs earlier.
    init(_ port: UInt16, to target: UInt16, idle: Duration = .seconds(60), most: Int = 64) {
        (wanted, self.target, self.idle, self.most) = (port, target, idle, most)
    }

    isolated deinit { release() }

    /// `nil`: not held now.
    var port: UInt16? { door?.port }

    /// Nothing happens when it is ours already. A program that is just being started has our files for some milliseconds, and so can keep a
    /// port taken that we gave back: only who still has it after a while is somebody else.
    func hold() async throws(Failure) {
        for _ in 0..<10 {
            do {
                return try take()
            } catch {
                guard error == .taken else { throw error }
            }
            // ended early, when nobody waits for it any more: then the next try is only sooner
            try? await Task.sleep(for: .milliseconds(10))
        }
        try take()
    }

    private func take() throws(Failure) {
        guard door == nil else { return }
        let line = try Self.listen(at: .six(any: false, wanted))
        let relay = Relay(to: target, idle: idle, most: most)
        let source = DispatchSource.makeReadSource(fileDescriptor: line, queue: DispatchQueue(label: "MirrorKit.side", qos: .userInitiated))
        let isClosed = DispatchSemaphore(value: 0)
        // not on the main actor, as they would be without the word
        source.setEventHandler { @Sendable in relay.greet(line) }
        source.setCancelHandler { @Sendable in
            close(line)
            isClosed.signal()
        }
        door = (source, Address.ofOurs(line)?.port ?? wanted, relay, isClosed)
        source.resume()
    }

    /// Everybody inside is sent away too.
    func release() {
        guard let door else { return }
        self.door = nil
        door.source.cancel()
        door.isClosed.wait()
        door.relay.end()
    }

    private static func listen(at address: Address) throws(Failure) -> Int32 {
        let line = socket(address.family, SOCK_STREAM, 0)
        guard line >= 0 else { throw .refused(errno) }
        // SO_REUSEADDR: connections that just ended do not keep it from us. It lets nobody else have the same address, SO_REUSEPORT would
        let isOurs = fcntl(line, F_SETFD, FD_CLOEXEC) == 0 && fcntl(line, F_SETFL, O_NONBLOCK) == 0
            && Relay.set(line, IPPROTO_IPV6, IPV6_V6ONLY, Int32(1)) && Relay.set(line, SOL_SOCKET, SO_REUSEADDR, Int32(1))
            && address.use { bind(line, $0, $1) } == 0
            && Darwin.listen(line, 64) == 0
        guard isOurs else {
            let why = errno
            close(line)
            throw why == EADDRINUSE ? .taken : .refused(why)
        }
        return line
    }
}

/// The connections of a held port, each on a thread of its own.
private final class Relay: Sendable {
    private struct Line { let guest, host: Int32 }
    private struct Now {
        var lines: [Int32: Line] = [:]
        var isOver = false
    }

    private static let piece = 256 * 1024
    private let target: UInt16
    private let idle: Duration
    private let most: Int
    private let now = OSAllocatedUnfairLock(initialState: Now())

    init(to target: UInt16, idle: Duration, most: Int) {
        (self.target, self.idle, self.most) = (target, idle, most)
    }

    func greet(_ door: Int32) {
        while true {
            let guest = accept(door, nil, nil)
            guard guest >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                // as when the app has no more files: whoever waits still waits, and this would be called again at once
                if errno != EWOULDBLOCK { usleep(100_000) }
                return
            }
            let host = socket(AF_INET, SOCK_STREAM, 0)
            let line = Line(guest: guest, host: host)
            guard host >= 0, prepare(guest), prepare(host), comesIn(line) else {
                close(guest)
                if host >= 0 { close(host) }
                continue
            }
            Thread.detachNewThread { [self] in
                lead(line)
                // first out of the list: `end` must not meet the number of a file that is another one by then
                now.withLock { $0.lines[guest] = nil }
                close(guest)
                close(host)
            }
        }
    }

    func end() {
        now.withLock { now in
            now.isOver = true
            for line in now.lines.values {
                shutdown(line.guest, SHUT_RDWR)
                shutdown(line.host, SHUT_RDWR)
            }
        }
    }

    private func comesIn(_ line: Line) -> Bool {
        now.withLock { now in
            guard !now.isOver, now.lines.count < most else { return false }
            now.lines[line.guest] = line
            return true
        }
    }

    private func prepare(_ line: Int32) -> Bool {
        let (seconds, rest) = idle.components
        let longest = timeval(tv_sec: Int(seconds), tv_usec: Int32(rest / 1_000_000_000_000))
        // what is accepted takes over that the door never waits
        return fcntl(line, F_SETFL, fcntl(line, F_GETFL) & ~O_NONBLOCK) == 0 && fcntl(line, F_SETFD, FD_CLOEXEC) == 0
            && Self.set(line, SOL_SOCKET, SO_NOSIGPIPE, Int32(1)) && Self.set(line, IPPROTO_TCP, TCP_NODELAY, Int32(1))
            && Self.set(line, SOL_SOCKET, SO_SNDTIMEO, longest)
    }

    static func set<T: BitwiseCopyable>(_ line: Int32, _ level: Int32, _ name: Int32, _ value: T) -> Bool {
        withUnsafePointer(to: value) { setsockopt(line, level, name, $0, socklen_t(MemoryLayout<T>.size)) } == 0
    }

    /// Until both sides have ended, one breaks off, or nothing moves any more.
    private func lead(_ line: Line) {
        guard Self.set(line.host, IPPROTO_TCP, TCP_CONNECTIONTIMEOUT, Int32(5)),
              Address.four(any: false, target).use({ connect(line.host, $0, $1) }) == 0 else { return }
        let room = UnsafeMutableRawBufferPointer.allocate(byteCount: Self.piece, alignment: 16)
        defer { room.deallocate() }
        let wait = Int32(clamping: Int64(idle / .milliseconds(1)))
        // a side that has ended is not asked any more: poll leaves out what is below 0
        var ways = [pollfd(fd: line.guest, events: Int16(POLLIN), revents: 0), pollfd(fd: line.host, events: Int16(POLLIN), revents: 0)]
        while ways.contains(where: { $0.fd >= 0 }) {
            let count = poll(&ways, 2, wait)
            if count < 0 && errno == EINTR { continue }
            guard count > 0 else { return }
            for (at, to) in [line.host, line.guest].enumerated() where ways[at].fd >= 0 && ways[at].revents != 0 {
                let got = read(ways[at].fd, room.baseAddress, room.count)
                if got < 0 && errno == EINTR { continue }
                guard got >= 0 else { return }
                if got == 0 {
                    shutdown(to, SHUT_WR)
                    ways[at].fd = -1
                } else if !Self.write(UnsafeRawBufferPointer(rebasing: room[..<got]), to: to) {
                    // an answer that came before the end of a long upload can be lost with it. The page takes only short ones
                    return
                }
            }
        }
    }

    /// `false`: it takes nothing any more.
    private static func write(_ data: UnsafeRawBufferPointer, to line: Int32) -> Bool {
        var sent = 0
        while sent < data.count {
            let more = Darwin.write(line, data.baseAddress! + sent, data.count - sent)
            if more < 0 && errno == EINTR { continue }
            guard more > 0 else { return false }
            sent += more
        }
        return true
    }
}
