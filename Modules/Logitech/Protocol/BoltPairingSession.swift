/// What the engine needs of an attempt under way, whatever the receiver.
@MainActor
protocol PairingAttempt: AnyObject {
    /// The notification flags before pairing, for a stop that cannot wait for the attempt to restore them.
    var flagsFound: UInt32? { get }
    /// Makes the receiver give up, for the same stop.
    var abandonRequest: HIDPPReport { get }
    func cancel()
}

/// Drives one pairing attempt on a Bolt receiver and leaves it as it was found.
@MainActor
final class BoltPairingSession: PairingAttempt {
    struct Timing {
        /// Just longer than the receiver looks.
        var discovery = Duration.seconds(31)
        /// Everything, the passkey included.
        var session = Duration.seconds(90)
    }

    private let receiver: BoltReceiver
    private let timing: Timing
    private var machine = BoltPairingMachine()
    private var hasPicked = false
    private(set) var flagsFound: UInt32?
    private var finished: CheckedContinuation<Void, Never>?
    private var onPhase: @MainActor (BoltPairingMachine.Phase) -> Void = { _ in }

    init(receiver: BoltReceiver, timing: Timing = Timing()) {
        self.receiver = receiver
        self.timing = timing
    }

    var abandonRequest: HIDPPReport {
        hasPicked ? receiver.cancelPairingRequest : receiver.stopDiscoveryRequest
    }

    /// `onPhase` is called when the receiver starts looking and at every step after. Returns `.paired` or `.failed`.
    func run(onPhase: @escaping @MainActor (BoltPairingMachine.Phase) -> Void = { _ in }) async -> BoltPairingMachine.Phase {
        let token = receiver.channel.observe { [weak self] report in
            guard let notification = BoltNotification(report) else { return }
            self?.feed(.notification(notification))
        }
        defer { receiver.channel.removeObserver(token) }

        let found: UInt32
        do {
            found = try await receiver.notificationFlags()
            flagsFound = found
        } catch {
            return .failed(.communication("The receiver did not answer (\(error))."))
        }
        do {
            try await receiver.setNotificationFlags(found | ReceiverFlags.wireless | ReceiverFlags.softwarePresent)
            if !machine.isFinished { try await receiver.startDiscovery() }
        } catch {
            feed(.refused(Self.failure(error)))
        }
        let timers = [after(timing.discovery, .discoveryExpired), after(timing.session, .sessionExpired)]
        defer { timers.forEach { $0.cancel() } }
        self.onPhase = onPhase
        if !machine.isFinished { onPhase(machine.phase) }
        await waitUntilFinished()
        await restore(found)
        return machine.phase
    }

    func pick(_ device: BoltDevice) {
        guard !hasPicked else { return }
        feed(.pick(device))
        guard case .pairing = machine.phase else { return }
        hasPicked = true
        Task { [weak self, receiver] in
            do {
                try await receiver.pair(device)
            } catch {
                self?.feed(.refused(Self.failure(error)))
            }
        }
    }

    func cancel() {
        feed(.cancel)
    }

    private static func failure(_ error: any Error) -> PairingMachine.Failure {
        if case HIDPPError.register(0x05) = error { return .receiverFull }
        return .communication("The receiver refused (\(error)).")
    }

    /// Each on its own: a refused cancel must not keep the flags from being restored.
    private func restore(_ found: UInt32) async {
        if case .failed = machine.phase {
            do {
                _ = try await receiver.channel.request(abandonRequest)
            } catch {
                logitechLog("could not end the pairing: \(error)")
            }
        }
        do {
            // Arrival notifications stay on: the module listens for reconnects.
            try await receiver.setNotificationFlags(found | ReceiverFlags.wireless)
        } catch {
            logitechLog("could not restore the receiver after pairing: \(error)")
        }
    }

    private func feed(_ input: BoltPairingMachine.Input) {
        let before = machine
        machine = machine.handling(input)
        if machine.isFinished {
            finished?.resume()
            finished = nil
        } else if machine.phase != before.phase {
            onPhase(machine.phase)
        }
    }

    private func waitUntilFinished() async {
        guard !machine.isFinished else { return }
        await withCheckedContinuation { finished = $0 }
    }

    private func after(_ delay: Duration, _ input: BoltPairingMachine.Input) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.feed(input)
        }
    }
}
