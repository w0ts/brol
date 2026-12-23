import Foundation
import Observation

/// Where a pairing attempt stands.
enum PairingStatus: Equatable, Sendable {
    case idle
    case opening
    /// Listening until `until`.
    case searching(until: Date)
    case paired
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .opening, .searching: true
        case .idle, .paired, .failed: false
        }
    }
}

/// The devices on the attached links: what the pane and the menu show, and what they change.
@MainActor
@Observable
final class LogitechEngine {
    static let unifyingProductIDs = [0xc52b, 0xc532]
    static let boltProductID = 0xc548
    private static let pollInterval = Duration.seconds(300)

    private struct Node {
        let channel: HIDPPChannel
        let isReceiver: Bool
        var token = 0
        /// The notification flags found, when this module had to change them.
        var flagsFound: UInt32?
    }

    private(set) var devices: [LogiDevice] = []
    private(set) var pairing = PairingStatus.idle
    private(set) var settings: LogitechSettings
    private(set) var hasBoltReceiver = false
    /// The last thing that could not be done, for the pane.
    private(set) var problem: String?
    var hasReceiver: Bool { nodes.values.contains(where: \.isReceiver) }

    @ObservationIgnored var onChange: () -> Void = {}
    @ObservationIgnored var onLowBattery: (LogiDevice) -> Void = { _ in }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let reader = DeviceReader()
    @ObservationIgnored private let replyTimeout: Duration
    @ObservationIgnored private let settleDelay: Duration
    private var nodes: [String: Node] = [:]
    @ObservationIgnored private var lowBattery = LowBatteryPolicy()
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var refreshAgain = false
    @ObservationIgnored private var delayed: Task<Void, Never>?
    @ObservationIgnored private var polling: Task<Void, Never>?
    @ObservationIgnored private var session: PairingSession?
    @ObservationIgnored private var pairingLink: String?
    @ObservationIgnored private var isStopped = false

    init(defaults: UserDefaults, replyTimeout: Duration = .seconds(2), settleDelay: Duration = .seconds(1)) {
        self.defaults = defaults
        self.replyTimeout = replyTimeout
        self.settleDelay = settleDelay
        settings = LogitechSettings.load(from: defaults)
    }

    func startPolling() {
        polling = Task { [weak self] in
            while !Task.isCancelled {
                do { try await Task.sleep(for: Self.pollInterval) } catch { return }
                self?.refresh()
            }
        }
    }

    /// A HID++ interface appeared. Bolt receivers are only noted: they are not handled.
    func attach(id: String, productID: Int, link: any HIDPPLink) {
        guard productID != Self.boltProductID else {
            hasBoltReceiver = true
            return
        }
        let channel = HIDPPChannel(link: link, timeout: replyTimeout)
        var node = Node(channel: channel, isReceiver: Self.unifyingProductIDs.contains(productID))
        node.token = channel.observe { [weak self] report in self?.received(report, on: id) }
        nodes[id] = node
        refreshSoon()
    }

    func detach(id: String) {
        if pairingLink == id { session?.cancel() }
        nodes.removeValue(forKey: id)?.channel.close()
        devices = devices.filter { $0.place.link != id }
        onChange()
    }

    /// Reads again after a short settle time: at wake, or when a device says it is back.
    func refreshSoon(after delay: Duration? = nil) {
        delayed?.cancel()
        let delay = delay ?? settleDelay
        delayed = Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.refresh()
        }
    }

    /// One read at a time; a call during it asks for another one after.
    func refresh() {
        guard !isStopped, !pairing.isRunning else { return }
        guard refreshing == nil else {
            refreshAgain = true
            return
        }
        refreshing = Task { [weak self] in
            await self?.readAll()
            self?.refreshing = nil
            if self?.refreshAgain == true {
                self?.refreshAgain = false
                self?.refresh()
            }
        }
    }

    /// For tests: returns once no read is waiting or running.
    func settle() async {
        await delayed?.value
        while let running = refreshing { await running.value }
    }

    // MARK: - Changes

    func update(_ next: LogitechSettings) {
        guard next != settings else { return }
        settings = next
        next.save(to: defaults)
        refresh()
        onChange()
    }

    func setBacklight(_ change: BacklightState.Change, for id: String) async {
        guard let entry = devices.first(where: { $0.id == id }), let node = nodes[entry.place.link] else { return }
        do {
            let device = HIDPPDevice(channel: node.channel, index: entry.place.index)
            let state = try await BacklightState.apply(change, to: device)
            devices = devices.map { current in
                guard current.id == id else { return current }
                var next = current
                next.backlight = state
                return next
            }
            problem = nil
        } catch {
            problem = "\(entry.name) did not take the backlight change (\(error))."
        }
        onChange()
    }

    func unpair(_ id: String) async {
        guard let entry = devices.first(where: { $0.id == id }), case let .receiver(link, slot) = entry.place,
              let node = nodes[link], !pairing.isRunning else { return }
        do {
            try await UnifyingReceiver(channel: node.channel).unpair(slot: slot)
            reader.forget(id)
            devices = devices.filter { $0.id != id }
            problem = nil
        } catch {
            problem = "The receiver did not remove \(entry.name) (\(error))."
        }
        onChange()
        refresh()
    }

    func pair() async {
        guard !pairing.isRunning, let (link, node) = nodes.first(where: { $0.value.isReceiver }) else { return }
        pairing = .opening
        pairingLink = link
        let session = PairingSession(receiver: UnifyingReceiver(channel: node.channel))
        self.session = session
        let outcome = await session.run { [weak self] in
            self?.pairing = .searching(until: Date().addingTimeInterval(Double(UnifyingReceiver.pairingSeconds)))
        }
        self.session = nil
        pairingLink = nil
        pairing = switch outcome {
        case .paired: .paired
        case .failed(.cancelled): .idle
        case let .failed(failure): .failed(Self.message(for: failure))
        case .opening, .searching: .idle
        }
        onChange()
        refresh()
    }

    func cancelPairing() {
        session?.cancel()
    }

    /// Gives back what was changed on the devices, without waiting for replies, and lets them go.
    func stop() {
        isStopped = true
        [delayed, polling, refreshing].forEach { $0?.cancel() }
        let channels = nodes.mapValues(\.channel)
        var last = reader.restoreRequests(on: channels)
        for (id, node) in nodes where node.isReceiver {
            let receiver = UnifyingReceiver(channel: node.channel)
            var found = node.flagsFound
            if pairingLink == id {
                last.append((node.channel, receiver.closeLockRequest))
                // The session restores them too late: the channel closes before it runs again.
                found = found ?? session?.flagsFound
            }
            if let found { last.append((node.channel, receiver.notificationFlagsRequest(found))) }
        }
        for (channel, report) in last {
            do { try channel.post(report) } catch { logitechLog("could not restore a setting: \(error)") }
        }
        cancelPairing()
        nodes.values.forEach { $0.channel.close() }
        nodes = [:]
        devices = []
    }

    static func message(for failure: PairingMachine.Failure) -> String {
        switch failure {
        case .lockNotOpened: "The receiver did not start listening."
        case .timedOut: "No new device appeared in time."
        case .notSupported: "The receiver does not support that device."
        case .receiverFull: "The receiver is full. Remove a device first."
        case let .receiver(code): "The receiver reported error \(code)."
        case .cancelled: "Cancelled."
        case let .communication(text): text
        }
    }

    // MARK: - Reading

    private func readAll() async {
        var found: [LogiDevice] = []
        for (id, node) in nodes.sorted(by: { $0.key < $1.key }) {
            do {
                if node.isReceiver {
                    try await listen(on: id)
                    found += try await reader.receiverDevices(
                        on: node.channel, link: id, keepRatchet: settings.keepRatchet
                    )
                } else if let device = try await reader.directDevice(
                    on: node.channel, link: id, keepRatchet: settings.keepRatchet
                ) {
                    found.append(device)
                }
            } catch {
                logitechLog("\(id): \(error)")
                found += devices.filter { $0.place.link == id }
            }
        }
        guard !isStopped else { return }
        devices = found.filter { nodes[$0.place.link] != nil }
        warnAboutBatteries()
        onChange()
    }

    /// The receiver only announces reconnects while its wireless notifications are on.
    private func listen(on id: String) async throws {
        guard let node = nodes[id] else { return }
        let receiver = UnifyingReceiver(channel: node.channel)
        let flags = try await receiver.notificationFlags()
        guard flags & UnifyingReceiver.wireless == 0, !isStopped else { return }
        nodes[id]?.flagsFound = flags
        try await receiver.setNotificationFlags(flags | UnifyingReceiver.wireless)
    }

    private func received(_ report: HIDPPReport, on link: String) {
        let back = if nodes[link]?.isReceiver == true, case .connection(_, true)? = ReceiverNotification(report) {
            true
        } else {
            devices.contains {
                $0.place.link == link && $0.place.index == report.device && $0.reconnectIndex == report.subID
                    && report.address >> 4 == 0
            }
        }
        if back { refreshSoon() }
    }

    private func warnAboutBatteries() {
        for device in devices {
            guard let battery = device.battery, device.isOnline else { continue }
            let step = lowBattery.observing(device.name, battery, threshold: settings.lowBatteryPercent)
            lowBattery = step.next
            if step.warn { onLowBattery(device) }
        }
    }
}
