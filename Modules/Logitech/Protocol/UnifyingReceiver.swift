/// The Unifying receiver's HID++ 1.0 registers. Ported in part from OpenLogi (see Logitech-NOTICE.txt);
/// pairing tables as in Solaar.
@MainActor
struct UnifyingReceiver: LogitechReceiver {
    /// Seconds the receiver keeps its pairing lock open.
    static let pairingSeconds: UInt8 = 30
    private static let pairingRegister: UInt8 = 0xb2

    let channel: HIDPPChannel

    func serial() async throws -> String {
        let reply = try await readInfo(0x03)
        return reply[1...4].map { $0 < 16 ? "0" + String($0, radix: 16) : String($0, radix: 16) }
            .joined().uppercased()
    }

    func paired(in slot: UInt8) async throws -> PairedSlot? {
        do {
            let pairing = try await readInfo(0x20 + slot - 1)
            let name = try await readInfo(0x40 + slot - 1)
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

    func openLock() async throws {
        _ = try await channel.request(write(Self.pairingRegister, [0x01, 0x00, Self.pairingSeconds]))
    }

    var closeLockRequest: HIDPPReport {
        write(Self.pairingRegister, [0x02, 0x00, 0x00])
    }

    func closeLock() async throws {
        _ = try await channel.request(closeLockRequest)
    }

    func unpair(slot: UInt8) async throws {
        _ = try await channel.request(write(Self.pairingRegister, [0x03, slot, 0x00]))
    }
}
