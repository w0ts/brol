/// Unifying pairing as a pure state machine. Ported from OpenLogi's pairing session (see Logitech-NOTICE.txt),
/// with its fix for a device announced before its link is up.
struct PairingMachine: Equatable, Sendable {
    enum Failure: Equatable, Sendable {
        case lockNotOpened
        case timedOut
        case notSupported
        case receiverFull
        case receiver(UInt8)
        case cancelled
        case communication(String)
    }

    enum Phase: Equatable, Sendable {
        /// Lock asked for, not yet confirmed by a `0x4a`.
        case opening
        /// `announced` is a slot that connected before its radio link was up.
        case searching(announced: UInt8?)
        case paired(slot: UInt8)
        case failed(Failure)
    }

    enum Input: Equatable, Sendable {
        case notification(ReceiverNotification)
        /// The lock was not confirmed in time; ignored once it was.
        case lockConfirmationExpired
        case sessionExpired
        case cancel
    }

    var phase: Phase = .opening
    /// Slots taken before the lock opened: their devices also announce themselves when they merely wake.
    var known: Set<UInt8> = []

    var isFinished: Bool {
        switch phase {
        case .paired, .failed: true
        case .opening, .searching: false
        }
    }

    func handling(_ input: Input) -> PairingMachine {
        guard !isFinished else { return self }
        return PairingMachine(phase: next(input), known: known)
    }

    private func next(_ input: Input) -> Phase {
        switch input {
        case let .notification(.lock(open, error)):
            lock(open: open, error: error)
        case let .notification(.connection(slot, established)):
            connection(slot: slot, established: established)
        case .lockConfirmationExpired:
            phase == .opening ? .failed(.lockNotOpened) : phase
        case .sessionExpired:
            .failed(.timedOut)
        case .cancel:
            .failed(.cancelled)
        }
    }

    private func lock(open: Bool, error: UInt8) -> Phase {
        if error != 0 { return .failed(Self.failure(code: error)) }
        if open { return phase == .opening ? .searching(announced: nil) : phase }
        switch phase {
        case .opening: return .failed(.lockNotOpened)
        // A clean close confirms the device announced while the lock was open.
        case let .searching(announced?): return .paired(slot: announced)
        default: return .failed(.timedOut)
        }
    }

    private func connection(slot: UInt8, established: Bool) -> Phase {
        guard case let .searching(announced) = phase else { return phase }
        // A known slot is only believed once the receiver closes its lock, and never over a new one.
        if known.contains(slot) { return .searching(announced: announced ?? slot) }
        return established ? .paired(slot: slot) : .searching(announced: slot)
    }

    /// The `0x4a` error codes.
    private static func failure(code: UInt8) -> Failure {
        switch code {
        case 0x01, 0x06: .timedOut
        case 0x02: .notSupported
        case 0x03: .receiverFull
        default: .receiver(code)
        }
    }
}
