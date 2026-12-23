/// HID++ framing. Ported in part from OpenLogi's `openlogi-hidpp` (see Logitech-NOTICE.txt).
///
/// A report is `[report id, device index, sub id / feature index, address / function, parameters…]`:
/// short (0x10) is 7 bytes, long (0x11) is 20.
struct HIDPPReport: Equatable, Sendable {
    static let shortID: UInt8 = 0x10
    static let longID: UInt8 = 0x11
    static let shortLength = 7
    static let longLength = 20

    let bytes: [UInt8]

    /// nil for anything that is not a whole HID++ report (keystrokes, DJ reports).
    init?(bytes: [UInt8]) {
        switch bytes.first {
        case Self.shortID where bytes.count >= Self.shortLength:
            self.bytes = Array(bytes.prefix(Self.shortLength))
        case Self.longID where bytes.count >= Self.longLength:
            self.bytes = Array(bytes.prefix(Self.longLength))
        default:
            return nil
        }
    }

    private init(id: UInt8, length: Int, device: UInt8, subID: UInt8, address: UInt8, params: [UInt8]) {
        let body = [id, device, subID, address] + params.prefix(length - 4)
        bytes = body + [UInt8](repeating: 0, count: length - body.count)
    }

    static func short(device: UInt8, subID: UInt8, address: UInt8, params: [UInt8] = []) -> HIDPPReport {
        HIDPPReport(id: shortID, length: shortLength, device: device, subID: subID, address: address, params: params)
    }

    static func long(device: UInt8, subID: UInt8, address: UInt8, params: [UInt8] = []) -> HIDPPReport {
        HIDPPReport(id: longID, length: longLength, device: device, subID: subID, address: address, params: params)
    }

    var device: UInt8 { bytes[1] }
    var subID: UInt8 { bytes[2] }
    var address: UInt8 { bytes[3] }
    /// The bytes after the address, padded with zeros to the 16 of a long report.
    var params: [UInt8] {
        let tail = Array(bytes.dropFirst(4))
        return tail + [UInt8](repeating: 0, count: max(0, 16 - tail.count))
    }
}

/// Why a request got no answer it could use.
enum HIDPPError: Error, Equatable {
    /// HID++ 1.0 error code (from a receiver, or for a device that is not there).
    case register(UInt8)
    /// HID++ 2.0 error code.
    case feature(UInt8)
    case timeout
    case write(String)
    case closed

    /// Codes a receiver answers for a device that is asleep, off or out of reach.
    var meansUnreachable: Bool {
        switch self {
        case .timeout: true
        case let .register(code): [0x04, 0x08, 0x09].contains(code)
        default: false
        }
    }
}

/// How an incoming report answers a request.
enum HIDPPReply: Equatable {
    case answer
    case failure(HIDPPError)

    private static let registerErrorID: UInt8 = 0x8f
    private static let featureErrorIndex: UInt8 = 0xff
    private static let longSubRegisterRead: UInt8 = 0x83

    /// nil when `report` does not belong to `request`.
    static func matching(_ report: HIDPPReport, to request: HIDPPReport) -> HIDPPReply? {
        guard report.device == request.device else { return nil }
        let isError = report.subID == registerErrorID || report.subID == featureErrorIndex
        if isError, report.address == request.subID, report.params[0] == request.address {
            let code = report.params[1]
            return .failure(report.subID == registerErrorID ? .register(code) : .feature(code))
        }
        guard report.subID == request.subID, report.address == request.address else { return nil }
        // Sub-registers share an address, so the echo tells the replies apart.
        if request.subID == longSubRegisterRead, report.params[0] != request.params[0] { return nil }
        return .answer
    }
}
