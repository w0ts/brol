/// Drives one pairing attempt on a receiver and leaves its lock closed and its flags as found.
@MainActor
final class PairingSession: PairingAttempt {
    struct Timing {
        /// The receiver confirms its lock within 2 s or not at all.
        var lockConfirmation = Duration.seconds(2)
        /// Longer than the 30 s lock, so that the receiver's own close decides.
        var session = Duration.seconds(40)
    }

    private let receiver: UnifyingReceiver
    private let timing: Timing
    private var machine = PairingMachine()
    /// The notification flags before pairing, for a stop that cannot wait for `run` to restore them.
    private(set) var flagsFound: UInt32?
    private var finished: CheckedContinuation<Void, Never>?
    private var onSearching: @MainActor () -> Void = {}

    init(receiver: UnifyingReceiver, timing: Timing = Timing()) {
        self.receiver = receiver
        self.timing = timing
    }

    /// `searching` is called once the receiver confirms it is listening. Returns `.paired` or `.failed`.
    func run(searching: @escaping @MainActor () -> Void = {}) async -> PairingMachine.Phase {
        onSearching = searching
        let token = receiver.channel.observe { [weak self] report in
            guard let notification = ReceiverNotification(report) else { return }
            self?.feed(.notification(notification))
        }
        defer { receiver.channel.removeObserver(token) }

        let found: UInt32
        do {
            found = try await receiver.notificationFlags()
            flagsFound = found
            machine.known = Set(try await receiver.pairedDevices().map(\.slot))
        } catch {
            return .failed(.communication("The receiver did not answer (\(error))."))
        }
        let timers = [
            after(timing.lockConfirmation, .lockConfirmationExpired),
            after(timing.session, .sessionExpired),
        ]
        defer { timers.forEach { $0.cancel() } }

        do {
            try await receiver.setNotificationFlags(
                found | ReceiverFlags.wireless | ReceiverFlags.softwarePresent
            )
            if !machine.isFinished {
                try await receiver.openLock()
            }
            await waitUntilFinished()
        } catch HIDPPError.register(0x05) {
            machine.phase = .failed(.receiverFull)
        } catch {
            machine.phase = .failed(.communication("The receiver refused (\(error))."))
        }
        await restore(found)
        return machine.phase
    }

    var abandonRequest: HIDPPReport { receiver.closeLockRequest }

    func cancel() {
        feed(.cancel)
    }

    /// Best effort: the receiver closes its lock by itself after 30 s anyway.
    private func restore(_ found: UInt32) async {
        do {
            if case .failed = machine.phase { try await receiver.closeLock() }
            // Arrival notifications stay on: the module listens for reconnects.
            try await receiver.setNotificationFlags(found | ReceiverFlags.wireless)
        } catch {
            logitechLog("could not restore the receiver after pairing: \(error)")
        }
    }

    private func feed(_ input: PairingMachine.Input) {
        let before = machine
        machine = machine.handling(input)
        if before.phase == .opening, case .searching = machine.phase { onSearching() }
        if machine.isFinished {
            finished?.resume()
            finished = nil
        }
    }

    private func waitUntilFinished() async {
        guard !machine.isFinished else { return }
        await withCheckedContinuation { finished = $0 }
    }

    private func after(_ delay: Duration, _ input: PairingMachine.Input) -> Task<Void, Never> {
        Task { [weak self] in
            do { try await Task.sleep(for: delay) } catch { return }
            self?.feed(input)
        }
    }
}
