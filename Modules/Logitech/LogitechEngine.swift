import Foundation
import Observation

/// Where a pairing attempt stands.
enum PairingStatus: Equatable, Sendable {
    case idle
    case opening
    /// Listening until `until`.
    case searching(until: Date)
    /// Bolt: the devices found so far, one of them to be picked.
    case discovering([BoltDevice], until: Date)
    /// Bolt: the picked device, and what to do on it once the receiver says so.
    case confirming(BoltDevice, BoltPasskey?)
    case paired
    case failed(String)

    var isRunning: Bool {
        switch self {
        case .opening, .searching, .discovering, .confirming: true
        case .idle, .paired, .failed: false
        }
    }
}

/// The devices on the attached links: what the pane and the menu show, and what they change.
@MainActor
@Observable
final class LogitechEngine {
    /// A receiver that is plugged in; `id` is its link.
    struct Receiver: Equatable, Identifiable {
        let id: String
        let family: ReceiverFamily
    }

    private static let pollInterval = Duration.seconds(300)

    private struct Node {
        let channel: HIDPPChannel
        /// nil for a device with a connection of its own.
        let family: ReceiverFamily?
        var token = 0
        /// The notification flags found, when this module had to change them.
        var flagsFound: UInt32?
    }

    private(set) var devices: [LogiDevice] = []
    private(set) var pairing = PairingStatus.idle
    private(set) var settings: LogitechSettings
    /// The receiver of the last pairing attempt, which `pairing` is about.
    private(set) var pairingLink: String?
    /// The last thing that could not be done, for the pane.
    private(set) var problem: String?
    var receivers: [Receiver] {
        nodes.compactMap { id, node in node.family.map { Receiver(id: id, family: $0) } }.sorted { $0.id < $1.id }
    }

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
    @ObservationIgnored private var attempt: (any PairingAttempt)?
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

    /// A HID++ interface appeared.
    func attach(id: String, productID: Int, link: any HIDPPLink) {
        let channel = HIDPPChannel(link: link, timeout: replyTimeout)
        var node = Node(channel: channel, family: ReceiverFamily(productID: productID))
        node.token = channel.observe { [weak self] report in self?.received(report, on: id) }
        nodes[id] = node
        refreshSoon()
    }

    func detach(id: String) {
        if pairingLink == id { attempt?.cancel() }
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
              let node = nodes[link], let family = node.family, !pairing.isRunning else { return }
        do {
            try await family.receiver(on: node.channel).unpair(slot: slot)
            reader.forget(id)
            devices = devices.filter { $0.id != id }
            problem = nil
        } catch {
            problem = "The receiver did not remove \(entry.name) (\(error))."
        }
        onChange()
        refresh()
    }

    func pair(on link: String) async {
        guard !pairing.isRunning, let node = nodes[link], let family = node.family else { return }
        pairing = .opening
        pairingLink = link
        pairing = switch family {
        case .unifying: await pairUnifying(node.channel)
        case .bolt: await pairBolt(node.channel)
        }
        attempt = nil
        onChange()
        refresh()
    }

    /// Bolt: pairs one of the devices found.
    func pick(_ device: BoltDevice) {
        (attempt as? BoltPairingSession)?.pick(device)
    }

    private func pairUnifying(_ channel: HIDPPChannel) async -> PairingStatus {
        let session = PairingSession(receiver: UnifyingReceiver(channel: channel))
        attempt = session
        let outcome = await session.run { [weak self] in
            self?.pairing = .searching(until: Date().addingTimeInterval(Double(UnifyingReceiver.pairingSeconds)))
        }
        return switch outcome {
        case .paired: .paired
        case let .failed(failure): Self.status(after: failure)
        case .opening, .searching: .idle
        }
    }

    private func pairBolt(_ channel: HIDPPChannel) async -> PairingStatus {
        let session = BoltPairingSession(receiver: BoltReceiver(channel: channel))
        attempt = session
        var until: Date?
        let outcome = await session.run { [weak self] phase in
            switch phase {
            case let .discovering(found):
                let end = until ?? Date().addingTimeInterval(Double(BoltReceiver.discoverySeconds))
                until = end
                self?.pairing = .discovering(found, until: end)
            case let .pairing(device, passkey):
                self?.pairing = .confirming(device, passkey)
            case .paired, .failed:
                break
            }
        }
        return switch outcome {
        case .paired: .paired
        case let .failed(failure): Self.status(after: failure)
        case .discovering, .pairing: .idle
        }
    }

    private static func status(after failure: PairingMachine.Failure) -> PairingStatus {
        failure == .cancelled ? .idle : .failed(message(for: failure))
    }

    func cancelPairing() {
        attempt?.cancel()
    }

    /// Gives back what was changed on the devices, without waiting for replies, and lets them go.
    func stop() {
        isStopped = true
        [delayed, polling, refreshing].forEach { $0?.cancel() }
        let channels = nodes.mapValues(\.channel)
        var last = reader.restoreRequests(on: channels)
        for (id, node) in nodes {
            guard let receiver = node.family?.receiver(on: node.channel) else { continue }
            var found = node.flagsFound
            if pairingLink == id, let attempt {
                last.append((node.channel, attempt.abandonRequest))
                // The attempt restores them too late: the channel closes before it runs again.
                found = found ?? attempt.flagsFound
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
        case .timedOut: "No device was paired in time."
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
                if let receiver = node.family?.receiver(on: node.channel) {
                    try await listen(to: receiver, on: id)
                    found += try await reader.receiverDevices(
                        of: receiver, link: id, keepRatchet: settings.keepRatchet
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
    private func listen(to receiver: any LogitechReceiver, on id: String) async throws {
        let flags = try await receiver.notificationFlags()
        guard flags & ReceiverFlags.wireless == 0, !isStopped else { return }
        nodes[id]?.flagsFound = flags
        try await receiver.setNotificationFlags(flags | ReceiverFlags.wireless)
    }

    private func received(_ report: HIDPPReport, on link: String) {
        let back = if nodes[link]?.family != nil, case .connection(_, true)? = ReceiverNotification(report) {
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
