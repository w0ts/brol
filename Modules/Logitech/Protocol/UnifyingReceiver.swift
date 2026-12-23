/// The Unifying receiver's HID++ 1.0 registers. Ported in part from OpenLogi (see Logitech-NOTICE.txt);
/// pairing tables as in Solaar.
@MainActor
struct UnifyingReceiver {
    static let index: UInt8 = 0xff
    static let slots: ClosedRange<UInt8> = 1...6
    /// Seconds the receiver keeps its pairing lock open.
    static let pairingSeconds: UInt8 = 30

    /// Bits of the notification register: device arrivals, and "software is listening".
    static let wireless: UInt32 = 0x00_0100
    static let softwarePresent: UInt32 = 0x00_0800

    private enum SubID {
        static let set: UInt8 = 0x80
        static let get: UInt8 = 0x81
        static let getLong: UInt8 = 0x83
    }

    private enum Register {
        static let notifications: UInt8 = 0x00
        static let connections: UInt8 = 0x02
        static let pairing: UInt8 = 0xb2
        static let info: UInt8 = 0xb5
    }

    struct PairedSlot: Equatable, Sendable {
        let slot: UInt8
        let wirelessPID: UInt16
        let kind: DeviceKind
        let name: String
    }

    let channel: HIDPPChannel

    func serial() async throws -> String {
        let reply = try await longRead(0x03)
        return reply[1...4].map { $0 < 16 ? "0" + String($0, radix: 16) : String($0, radix: 16) }
            .joined().uppercased()
    }

    /// The device paired in `slot`, awake or not; nil for an empty slot.
    func paired(in slot: UInt8) async throws -> PairedSlot? {
        do {
            let pairing = try await longRead(0x20 + slot - 1)
            let name = try await longRead(0x40 + slot - 1)
            let length = min(Int(name[1]), name.count - 2)
            return PairedSlot(
                slot: slot,
                wirelessPID: UInt16(pairing[3]) << 8 | UInt16(pairing[4]),
                kind: DeviceKind(receiverType: pairing[7]),
                name: String(decoding: name[2..<(2 + length)], as: UTF8.self)
            )
        } catch HIDPPError.register {
            return nil
        }
    }

    func pairedDevices() async throws -> [PairedSlot] {
        var found: [PairedSlot] = []
        for slot in Self.slots {
            if let device = try await paired(in: slot) { found.append(device) }
        }
        return found
    }

    func notificationFlags() async throws -> UInt32 {
        let params = try await channel.request(
            .short(device: Self.index, subID: SubID.get, address: Register.notifications)
        ).params
        return UInt32(params[0]) << 16 | UInt32(params[1]) << 8 | UInt32(params[2])
    }

    func notificationFlagsRequest(_ flags: UInt32) -> HIDPPReport {
        write(Register.notifications, [UInt8(flags >> 16 & 0xff), UInt8(flags >> 8 & 0xff), UInt8(flags & 0xff)])
    }

    func setNotificationFlags(_ flags: UInt32) async throws {
        _ = try await channel.request(notificationFlagsRequest(flags))
    }

    func openLock() async throws {
        _ = try await channel.request(write(Register.pairing, [0x01, 0x00, Self.pairingSeconds]))
    }

    var closeLockRequest: HIDPPReport {
        write(Register.pairing, [0x02, 0x00, 0x00])
    }

    func closeLock() async throws {
        _ = try await channel.request(closeLockRequest)
    }

    func unpair(slot: UInt8) async throws {
        _ = try await channel.request(write(Register.pairing, [0x03, slot, 0x00]))
    }

    private func write(_ register: UInt8, _ params: [UInt8]) -> HIDPPReport {
        .short(device: Self.index, subID: SubID.set, address: register, params: params)
    }

    /// The 16 bytes of a `0xB5` sub-register; byte 0 echoes the sub-register.
    private func longRead(_ sub: UInt8) async throws -> [UInt8] {
        try await channel.request(
            .short(device: Self.index, subID: SubID.getLong, address: Register.info, params: [sub])
        ).params
    }
}
