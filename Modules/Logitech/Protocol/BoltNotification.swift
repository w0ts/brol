/// A device ready to pair, as the Bolt receiver found it.
struct BoltDevice: Equatable, Sendable, Identifiable {
    /// Its Bluetooth address, which it is paired by.
    let address: [UInt8]
    /// Bit 0: the passkey is typed on it. Otherwise it is clicked.
    let authentication: UInt8
    let type: UInt8
    let name: String

    var id: [UInt8] { address }
    var kind: DeviceKind { DeviceKind(receiverType: type) }
    var typesPasskey: Bool { authentication & 1 != 0 }
    /// Bits of the passkey: 20 for a keyboard, 10 for anything else.
    var entropy: UInt8 { type & 0x0f == 1 ? 20 : 10 }
}

/// What the user does on the new device to prove that it is theirs.
enum BoltPasskey: Equatable, Sendable {
    enum Click: Equatable, Sendable { case left, right }

    /// Type these digits on it, then Enter.
    case type(String)
    /// Click this on it, then both buttons together.
    case click([Click])

    private static let clickBits = 10

    init?(digits: String, for device: BoltDevice) {
        guard let value = UInt32(digits) else { return nil }
        self = device.typesPasskey ? .type(digits) : .click(
            (0..<Self.clickBits).reversed().map { value & (1 << $0) == 0 ? .left : .right }
        )
    }
}

/// What a Bolt receiver says while it looks for and pairs devices. Ported from OpenLogi (see Logitech-NOTICE.txt).
enum BoltNotification: Equatable {
    /// `0x4f`, in two reports with the same counter.
    case details(counter: UInt16, address: [UInt8], authentication: UInt8, type: UInt8)
    case name(counter: UInt16, String)
    /// `0x4d`; nil when it is not made of digits.
    case passkey(String?)
    /// `0x54`: done.
    case paired(slot: UInt8)
    /// `0x53`, `0x54`.
    case error(UInt8)

    init?(_ report: HIDPPReport) {
        guard report.device == ReceiverRegister.index else { return nil }
        let params = report.params
        switch report.subID {
        case 0x4f:
            let counter = UInt16(report.address) | UInt16(params[0]) << 8
            switch params[1] {
            case 0:
                self = .details(counter: counter, address: Array(params[6..<12]), authentication: params[14],
                                type: params[3])
            case 1:
                self = .name(counter: counter, String(decoding: params[3...].prefix(Int(params[2])), as: UTF8.self))
            default:
                return nil
            }
        case 0x4d:
            let digits = params[..<6].prefix { $0 != 0 }
            let isNumber = !digits.isEmpty && digits.allSatisfy { (0x30...0x39).contains($0) }
            self = .passkey(isNumber ? String(decoding: digits, as: UTF8.self) : nil)
        case 0x53 where params[0] != 0, 0x54 where params[0] != 0:
            self = .error(params[0])
        case 0x54 where report.address == 2:
            self = .paired(slot: params[7])
        default:
            return nil
        }
    }
}
