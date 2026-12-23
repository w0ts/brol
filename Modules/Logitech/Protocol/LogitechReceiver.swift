enum ReceiverFamily: Equatable, Sendable {
    case unifying, bolt

    init?(productID: Int) {
        switch productID {
        case 0xc52b, 0xc532: self = .unifying
        case 0xc548: self = .bolt
        default: return nil
        }
    }

    var name: String {
        switch self {
        case .unifying: "Unifying"
        case .bolt: "Bolt"
        }
    }

    @MainActor
    func receiver(on channel: HIDPPChannel) -> any LogitechReceiver {
        switch self {
        case .unifying: UnifyingReceiver(channel: channel)
        case .bolt: BoltReceiver(channel: channel)
        }
    }
}

struct PairedSlot: Equatable, Sendable {
    let slot: UInt8
    let wirelessPID: UInt16
    let kind: DeviceKind
    let name: String
}

/// What both receiver families can do, over their HID++ 1.0 registers.
@MainActor
protocol LogitechReceiver {
    var channel: HIDPPChannel { get }
    /// The device paired in `slot`, awake or not; nil for an empty slot.
    func paired(in slot: UInt8) async throws -> PairedSlot?
    func unpair(slot: UInt8) async throws
}

/// Bits of the notification register, the same for both families.
enum ReceiverFlags {
    /// Device arrivals.
    static let wireless: UInt32 = 0x00_0100
    /// Software is listening.
    static let softwarePresent: UInt32 = 0x00_0800
}

/// How the receiver itself is addressed, and the HID++ 1.0 register operations.
enum ReceiverRegister {
    static let index: UInt8 = 0xff
    static let slots: ClosedRange<UInt8> = 1...6
    static let notifications: UInt8 = 0x00
    static let info: UInt8 = 0xb5

    enum SubID {
        static let set: UInt8 = 0x80
        static let get: UInt8 = 0x81
        static let setLong: UInt8 = 0x82
        static let getLong: UInt8 = 0x83
    }
}

extension LogitechReceiver {
    func pairedDevices() async throws -> [PairedSlot] {
        var found: [PairedSlot] = []
        for slot in ReceiverRegister.slots {
            if let device = try await paired(in: slot) { found.append(device) }
        }
        return found
    }

    func notificationFlags() async throws -> UInt32 {
        let params = try await channel.request(.short(
            device: ReceiverRegister.index, subID: ReceiverRegister.SubID.get, address: ReceiverRegister.notifications
        )).params
        return UInt32(params[0]) << 16 | UInt32(params[1]) << 8 | UInt32(params[2])
    }

    func notificationFlagsRequest(_ flags: UInt32) -> HIDPPReport {
        write(ReceiverRegister.notifications,
              [UInt8(flags >> 16 & 0xff), UInt8(flags >> 8 & 0xff), UInt8(flags & 0xff)])
    }

    func setNotificationFlags(_ flags: UInt32) async throws {
        _ = try await channel.request(notificationFlagsRequest(flags))
    }

    func write(_ register: UInt8, _ params: [UInt8]) -> HIDPPReport {
        .short(device: ReceiverRegister.index, subID: ReceiverRegister.SubID.set, address: register, params: params)
    }

    /// The 16 bytes of a `0xB5` sub-register; byte 0 echoes the sub-register.
    func readInfo(_ sub: UInt8, _ argument: UInt8 = 0) async throws -> [UInt8] {
        try await channel.request(.short(
            device: ReceiverRegister.index, subID: ReceiverRegister.SubID.getLong, address: ReceiverRegister.info,
            params: [sub, argument]
        )).params
    }
}
