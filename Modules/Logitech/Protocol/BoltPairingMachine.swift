/// Bolt pairing as a pure state machine: find devices, pair the picked one, show its passkey.
struct BoltPairingMachine: Equatable, Sendable {
    enum Phase: Equatable, Sendable {
        case discovering([BoltDevice])
        /// The passkey is nil until the receiver sends it.
        case pairing(BoltDevice, BoltPasskey?)
        case paired(slot: UInt8)
        case failed(PairingMachine.Failure)
    }

    enum Input: Equatable, Sendable {
        case notification(BoltNotification)
        case pick(BoltDevice)
        /// The receiver stopped looking; ignored once a device is picked.
        case discoveryExpired
        case sessionExpired
        case refused(PairingMachine.Failure)
        case cancel
    }

    /// The first of a device's two reports, waiting for the other.
    private struct Partial: Equatable, Sendable {
        var details: BoltNotification?
        var name: String?
    }

    private(set) var phase: Phase = .discovering([])
    private var partials: [UInt16: Partial] = [:]

    var isFinished: Bool {
        switch phase {
        case .paired, .failed: true
        case .discovering, .pairing: false
        }
    }

    func handling(_ input: Input) -> BoltPairingMachine {
        guard !isFinished else { return self }
        var next = self
        switch (input, phase) {
        case let (.notification(notification), _): next.receive(notification)
        case let (.pick(device), .discovering(found)) where found.contains(device): next.phase = .pairing(device, nil)
        case (.discoveryExpired, .discovering), (.sessionExpired, _): next.phase = .failed(.timedOut)
        case let (.refused(failure), _): next.phase = .failed(failure)
        case (.cancel, _): next.phase = .failed(.cancelled)
        case (.pick, _), (.discoveryExpired, _): break
        }
        return next
    }

    private mutating func receive(_ notification: BoltNotification) {
        switch (notification, phase) {
        case let (.details(counter, _, _, _), .discovering):
            partials[counter, default: Partial()].details = notification
            list(counter)
        case let (.name(counter, name), .discovering):
            partials[counter, default: Partial()].name = name
            list(counter)
        case let (.passkey(digits), .pairing(device, _)):
            // Never a made-up sequence: without its digits the pairing cannot be confirmed.
            guard let digits, let passkey = BoltPasskey(digits: digits, for: device) else {
                phase = .failed(.communication("The receiver sent a passkey that cannot be read."))
                return
            }
            phase = .pairing(device, passkey)
        case let (.paired(slot), .pairing):
            phase = .paired(slot: slot)
        case let (.error(code), _):
            // 1: the device did not answer, or the passkey was not entered, in time.
            phase = .failed(code == 1 ? .timedOut : .receiver(code))
        case (.details, _), (.name, _), (.passkey, _), (.paired, _):
            break
        }
    }

    /// Once both reports are there. A device is reported again and again, each time with another counter.
    private mutating func list(_ counter: UInt16) {
        guard case let .discovering(found) = phase, let partial = partials[counter], let name = partial.name,
              case let .details(_, address, authentication, type)? = partial.details else { return }
        partials[counter] = nil
        guard !found.contains(where: { $0.address == address }) else { return }
        let device = BoltDevice(address: address, authentication: authentication, type: type, name: name)
        phase = .discovering(found + [device])
    }
}
