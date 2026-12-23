/// The Bolt receiver's HID++ 1.0 registers. Ported from OpenLogi (see Logitech-NOTICE.txt).
@MainActor
struct BoltReceiver: LogitechReceiver {
    /// Seconds the receiver looks for devices.
    static let discoverySeconds: UInt8 = 30
    private static let discoveryRegister: UInt8 = 0xc0
    private static let pairingRegister: UInt8 = 0xc1

    let channel: HIDPPChannel

    func paired(in slot: UInt8) async throws -> PairedSlot? {
        let pairing: [UInt8]
        do {
            pairing = try await readInfo(0x50 + slot)
        } catch HIDPPError.register {
            return nil
        }
        return PairedSlot(
            slot: slot,
            wirelessPID: UInt16(pairing[3]) << 8 | UInt16(pairing[2]),
            kind: DeviceKind(receiverType: pairing[1]),
            name: try await name(in: slot) ?? "Logitech device \(slot)"
        )
    }

    /// nil when the receiver has no name for the slot.
    private func name(in slot: UInt8) async throws -> String? {
        let first: [UInt8]
        do {
            first = try await readInfo(0x60 + slot, 1)
        } catch HIDPPError.register {
            return nil
        }
        guard BoltName.continues(first) else { return BoltName.joining(first, nil) }
        do {
            return BoltName.joining(first, try await readInfo(0x60 + slot, 2))
        } catch let error as HIDPPError where error != .closed {
            // The first 13 bytes are name enough.
            logitechLog("could not read the rest of the name in slot \(slot): \(error)")
            return BoltName.joining(first, nil)
        }
    }

    func startDiscovery() async throws {
        _ = try await channel.request(write(Self.discoveryRegister, [Self.discoverySeconds, 0x01, 0x00]))
    }

    var stopDiscoveryRequest: HIDPPReport {
        write(Self.discoveryRegister, [Self.discoverySeconds, 0x02, 0x00])
    }

    /// Into the first free slot. The receiver then asks for a passkey.
    func pair(_ device: BoltDevice) async throws {
        _ = try await channel.request(
            writeLong([0x01, 0x00] + device.address + [device.authentication, device.entropy])
        )
    }

    var cancelPairingRequest: HIDPPReport {
        writeLong([0x02])
    }

    func unpair(slot: UInt8) async throws {
        _ = try await channel.request(writeLong([0x03, slot]))
    }

    private func writeLong(_ params: [UInt8]) -> HIDPPReport {
        .long(device: ReceiverRegister.index, subID: ReceiverRegister.SubID.setLong,
              address: Self.pairingRegister, params: params)
    }
}

/// A paired device's name: `[sub-register, 1, length, 13 bytes]`, then `[sub-register, 2, 14 bytes]` for a longer one.
enum BoltName {
    private static let firstBytes = 13
    private static let secondBytes = 14

    static func continues(_ first: [UInt8]) -> Bool {
        Int(first[2]) > firstBytes
    }

    /// Joined before decoding, so a character split across the two parts survives. nil when there is no name.
    static func joining(_ first: [UInt8], _ second: [UInt8]?) -> String? {
        let length = Int(first[2])
        var bytes = Array(first[3...].prefix(min(length, firstBytes)))
        if let second, second[1] == 2 {
            bytes += second[2...].prefix(min(max(0, length - firstBytes), secondBytes))
        }
        return bytes.isEmpty ? nil : String(decoding: bytes, as: UTF8.self)
    }
}
