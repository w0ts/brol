/// A HID++ 2.0 device behind a channel: direct (index 0xff) or a receiver slot.
@MainActor
struct HIDPPDevice {
    /// Marks our replies apart from other programs'. OpenLogi leases ids from 2 up, the Linux kernel uses 1.
    static let softwareID: UInt8 = 0x0d
    nonisolated static let directIndex: UInt8 = 0xff

    let channel: HIDPPChannel
    let index: UInt8

    struct Feature: Equatable, Sendable {
        let index: UInt8
        let version: UInt8
    }

    /// The report for a function call: long, which every HID++ 2.0 device takes on any transport.
    func request(_ feature: Feature, function: UInt8, params: [UInt8] = []) -> HIDPPReport {
        .long(device: index, subID: feature.index, address: (function << 4) | Self.softwareID, params: params)
    }

    /// The 16 parameter bytes of the reply.
    @discardableResult
    func call(_ feature: Feature, function: UInt8, params: [UInt8] = []) async throws -> [UInt8] {
        try await channel.request(request(feature, function: function, params: params)).params
    }

    /// nil when the device does not have the feature.
    func feature(_ id: UInt16) async throws -> Feature? {
        let root = Feature(index: 0, version: 0)
        let reply = try await call(root, function: 0, params: [UInt8(id >> 8), UInt8(id & 0xff), 0])
        return reply[0] == 0 ? nil : Feature(index: reply[0], version: reply[2])
    }

    /// True when the device answers: it is on and linked.
    func ping() async throws -> Bool {
        do {
            _ = try await call(Feature(index: 0, version: 0), function: 1, params: [0, 0, 0x5a])
            return true
        } catch let error as HIDPPError where error.meansUnreachable {
            return false
        }
    }
}
