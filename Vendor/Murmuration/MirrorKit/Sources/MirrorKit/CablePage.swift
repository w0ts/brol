import Foundation
import os

/// The goggles' web page over the USB cable, under one address that is always the same. As long as this runs, `adb` carries that port of
/// this Mac, and only of this Mac, to the page's socket on the goggles. It is set again whenever goggles appear. `adb` cannot have the
/// port that needs no number in the address: that one is ours, and leads to `adb`'s.
@MainActor
public final class CablePage {
    public enum State: Equatable, Sendable {
        case noGoggles, ready
        /// Another app has the port. It is never changed for another one: the address would be another one too.
        case portTaken
        case failed
        case noAdb
    }

    /// What can be opened of it.
    public enum Tab: String, CaseIterable, Sendable {
        case home = ""
        case screen

        var title: String {
            switch self {
            case .home: "Web Page"
            case .screen: "Goggles Screen on Mac"
            }
        }
    }

    /// `os/plugins/airdrop/src/door.rs` lets in this name with this port and with none, and nothing else.
    nonisolated static let port = 7333
    nonisolated public static let address = "http://goggles.localhost:\(port)/"
    nonisolated static let shortPort = 80
    nonisolated public static let shortAddress = "http://goggles.localhost/"
    nonisolated static let here = "tcp:\(port)"
    nonisolated static let socket = "localfilesystem:/data/tinkerglass/run/airdrop/usb.sock"
    /// A phone may be there too.
    nonisolated static let isGoggles = "test -d /data/tinkerglass/run"

    public private(set) var state = State.noGoggles {
        didSet { if state != oldValue { onChange?() } }
    }
    /// While `ready`: the address without a port leads there, too. Another app can have that port.
    public private(set) var isShort = false {
        didSet { if isShort != oldValue { onChange?() } }
    }
    /// Why not: another app has it, or macOS does not give it.
    private var isShortTaken = false
    public var onChange: (() -> Void)?
    /// `nil`: only the address with the port.
    private let door: LocalDoor?
    var hasShortAddress: Bool { door != nil }
    private let log: Logger
    private let adb: Adb
    private let curl: Tool
    private let lsof: Tool
    private let again: Duration
    private var watch: HelperProcess?
    private var isOn = false
    /// Which list of devices it was: what an earlier one still leads to does not count.
    private var run = 0
    private var devices: [String] = []
    /// The goggles to which this app made the way. Only its own is removed by it: another program may need the other one.
    private var mine: String?
    /// One look after the other: two at once would take each other's way for a stranger's.
    private var look: Task<Void, Never>?
    private var retry: Task<Void, Never>?
    /// How often goggles are looked at that do not run our software yet, as just after their start. It may be a phone.
    private var triesLeft = 0
    private static let tries = 12

    convenience init(adb: Adb, hasShortAddress: Bool, log: Logger) {
        self.init(adb: adb, curl: Tool(["/usr/bin/curl"]), lsof: Tool(["/usr/sbin/lsof"]), again: .seconds(10),
                  door: hasShortAddress ? LocalDoor(port: UInt16(Self.shortPort), to: UInt16(Self.port)) : nil, log: log)
    }

    /// `again`: after `adb` ended, as when another program starts its own.
    init(adb: Adb, curl: Tool, lsof: Tool, again: Duration, door: LocalDoor?, log: Logger = Logger()) {
        (self.adb, self.curl, self.lsof, self.again, self.door, self.log) = (adb, curl, lsof, again, door, log)
    }

    public func start() {
        isOn = true
        guard watch == nil else { return }
        guard let adb = tool else {
            become(.noAdb)
            return later { $0.start() }
        }
        let words = adb.words(["track-devices", "-l"])
        do {
            watch = try HelperProcess(words.program, words.arguments, cut: DeviceLists()) { [weak self] list in
                self?.changed(list)
            } ended: { [weak self] in
                self?.ended()
            }
        } catch {
            ended()
        }
    }

    public func stop() {
        isOn = false
        run += 1
        retry?.cancel()
        watch?.stop()
        devices = []
        // the app may be about to end: it does not wait long for an `adb` that hangs
        if mine != nil { tool?.runAndWait(["forward", "--remove", Self.here], within: .seconds(2)) }
        mine = nil
        become(.noGoggles)
    }

    /// Where the page answers. `nil`: nowhere, for on the goggles it can be off, and the Wi-Fi too. Goggles with an older version do not
    /// know the short address.
    func whereItAnswers(_ tab: Tab = .home) async -> String? {
        if isShort, await isPage(Self.shortAddress) { return Self.shortAddress + tab.rawValue }
        return await isPage(Self.address) ? Self.address + tab.rawValue : nil
    }

    /// Over the cable it needs no login, and in an older version one.
    private func isPage(_ address: String) async -> Bool {
        ["200", "401"].contains(await curl.run(["-s", "-o", "/dev/null", "-m", "4", "-w", "%{http_code}", address]).said)
    }

    /// A port may be free by now, or what another program made is gone with it.
    func lookAgain() {
        guard isOn else { return }
        guard watch != nil else { return start() }
        if state == .ready { openShort() }
        triesLeft = Self.tries
        check()
    }

    private var tool: Tool? { adb.find().map { Tool([$0.path]) } }

    private func later(_ what: @escaping @MainActor (CablePage) -> Void) {
        retry?.cancel()
        retry = Task { [weak self, again] in
            try? await Task.sleep(for: again)
            guard !Task.isCancelled, let self, isOn else { return }
            what(self)
        }
    }

    private func openShort() {
        guard let door else { return }
        do {
            try door.open()
        } catch {
            isShortTaken = error == .taken
            log.info("port \(Self.shortPort): \(String(describing: error), privacy: .public)")
        }
        isShort = door.isOpen
    }

    private func become(_ now: State) {
        if now == .ready {
            openShort()
        } else {
            door?.close()
            isShort = false
        }
        state = now
    }

    private func ended() {
        watch = nil
        run += 1
        (devices, mine) = ([], nil)
        become(.noGoggles)
        guard isOn else { return }
        later { $0.start() }
    }

    private func changed(_ list: String) {
        devices = DeviceLists.onCable(list)
        // `adb` forgets the way with the cable
        if let mine, !devices.contains(mine) { self.mine = nil }
        triesLeft = Self.tries
        check()
    }

    private func check() {
        run += 1
        retry?.cancel()
        let (number, before) = (run, look)
        guard isOn, !devices.isEmpty, tool != nil else { return become(.noGoggles) }
        look = Task {
            await before?.value
            // a newer one waits
            guard isOn, run == number, let adb = tool else { return }
            let (now, made) = await connect(devices, adb)
            if let made { await keep(made, adb) }
            guard isOn, run == number else { return }
            become(now)
            guard now == .noGoggles, triesLeft > 0 else { return }
            triesLeft -= 1
            later { $0.check() }
        }
    }

    /// A newer look may be waiting: what this one made is ours all the same, unless it is gone with the cable.
    private func keep(_ made: String, _ adb: Tool) async {
        if !isOn {
            await adb.run(["forward", "--remove", Self.here])
        } else if devices.contains(made) {
            mine = made
        }
    }

    /// `made`: the goggles to which the way was made now.
    private func connect(_ devices: [String], _ adb: Tool) async -> (State, made: String?) {
        for device in devices where await adb.run(["-s", device, "shell", Self.isGoggles]).code == 0 {
            // another program may have made it, and keeps it
            if await adb.run(["forward", "--list"]).said.contains(" \(Self.here) \(Self.socket)") {
                guard await isOpenToAll() else { return (.ready, nil) }
                if mine != nil { await adb.run(["forward", "--remove", Self.here]) }
                mine = nil
                return (.failed, nil)
            }
            // `adb` itself does not tell: it takes the IPv6 side of a port whose other side somebody has. Refused: nobody is there
            if await curl.run(["-s", "-o", "/dev/null", "-m", "2", Self.address]).code != Tool.refused {
                return (.portTaken, nil)
            }
            let done = await adb.run(["-s", device, "forward", Self.here, Self.socket])
            guard done.code == 0 else { return (done.said.contains("in use") ? .portTaken : .failed, nil) }
            if await isOpenToAll() {
                await adb.run(["forward", "--remove", Self.here])
                return (.failed, nil)
            }
            return (.ready, device)
        }
        return (.noGoggles, nil)
    }

    /// An `adb` that was told to serve the whole network (-a) would let it in: not with us.
    private func isOpenToAll() async -> Bool {
        await lsof.run(["-nP", "-iTCP:\(Self.port)", "-sTCP:LISTEN", "-Fn"]).said.contains("n*:")
    }

    /// For the menu.
    func text(_ tab: Tab = .home) -> String {
        switch state {
        case .ready where tab == .home && door != nil && !isShort:
            "\(tab.title), Port \(Self.port): Port \(Self.shortPort) \(isShortTaken ? "Used by Another App" : "Not Available")"
        case .ready: tab.title
        case .noGoggles: "\(tab.title): No Goggles on USB"
        case .portTaken: "\(tab.title): Port \(Self.port) Used by Another App"
        case .failed: "\(tab.title): USB Connection Failed"
        case .noAdb: "\(tab.title): adb Not Installed"
        }
    }
}

/// What `adb track-devices -l` writes: four hexadecimal digits, and as many bytes with a line for each device.
struct DeviceLists: Cuts {
    private var rest = Data()

    mutating func add(_ data: Data) -> [String] {
        rest.append(data)
        var all: [String] = []
        while let size = Int(String(decoding: rest.prefix(4), as: UTF8.self), radix: 16), rest.count >= 4 + size {
            all.append(String(decoding: rest.dropFirst(4).prefix(size), as: UTF8.self))
            rest = Data(rest.dropFirst(4 + size))
        }
        return all
    }

    /// Those that let us in, over USB: `adb` can have goggles in the Wi-Fi too.
    static func onCable(_ list: String) -> [String] {
        list.split(separator: "\n").compactMap { line in
            let words = line.split(whereSeparator: \.isWhitespace)
            guard words.count > 2, words[1] == "device", words.contains(where: { $0.hasPrefix("usb:") }) else { return nil }
            return String(words[0])
        }
    }
}

/// A program that answers and ends. One that hangs, as `adb` with goggles that are frozen, is ended.
struct Tool: Sendable {
    struct Answer: Sendable {
        let code: Int32
        let said: String
    }

    /// `curl`'s: nothing listens on that port.
    static let refused: Int32 = 7
    private static let longest = Duration.seconds(8)
    private let command: [String]

    init(_ command: [String]) {
        self.command = command
    }

    func words(_ more: [String]) -> (program: URL, arguments: [String]) {
        (URL(filePath: command[0]), command.dropFirst() + more)
    }

    @discardableResult
    func run(_ more: [String]) async -> Answer {
        await withCheckedContinuation { done in
            DispatchQueue.global(qos: .userInitiated).async { done.resume(returning: runAndWait(more)) }
        }
    }

    @discardableResult
    func runAndWait(_ more: [String], within limit: Duration = longest) -> Answer {
        let (process, output) = (Process(), Pipe())
        (process.executableURL, process.arguments) = words(more)
        process.standardInput = FileHandle.nullDevice
        (process.standardOutput, process.standardError) = (output, output)
        do {
            try process.run()
        } catch {
            return Answer(code: -1, said: error.localizedDescription)
        }
        let (all, isOver) = (OSAllocatedUnfairLock(initialState: Data()), DispatchSemaphore(value: 0))
        let reader = output.fileHandleForReading
        Thread.detachNewThread {
            let said = reader.readDataToEndOfFile()
            all.withLock { $0 = said }
            isOver.signal()
        }
        let seconds = Double(limit.components.seconds) + Double(limit.components.attoseconds) / 1e18
        guard isOver.wait(timeout: .now() + seconds) == .success else {
            kill(process.processIdentifier, SIGKILL)
            process.waitUntilExit()
            return Answer(code: -1, said: "no answer")
        }
        process.waitUntilExit()
        return Answer(code: process.terminationStatus, said: String(decoding: all.withLock { $0 }, as: UTF8.self))
    }
}
