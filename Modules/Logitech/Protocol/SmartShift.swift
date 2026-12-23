/// The MX wheel: `0x2110` SmartShift, or `0x2111` on newer mice.
struct WheelState: Equatable, Sendable {
    static let ratchetMode: UInt8 = 2
    /// The speed at which the wheel lets go; 0xff is never.
    static let neverDisengage: UInt8 = 0xff
    static let alwaysRatchet = WheelState(mode: ratchetMode, autoDisengage: neverDisengage)

    let mode: UInt8
    let autoDisengage: UInt8

    var isAlwaysRatchet: Bool { self == Self.alwaysRatchet }
}

struct SmartShift: Equatable, Sendable {
    static let feature: UInt16 = 0x2110
    static let enhancedFeature: UInt16 = 0x2111

    let feature: HIDPPDevice.Feature
    let enhanced: Bool

    @MainActor
    static func find(on device: HIDPPDevice) async throws -> SmartShift? {
        if let feature = try await device.feature(enhancedFeature) {
            return SmartShift(feature: feature, enhanced: true)
        }
        return try await device.feature(Self.feature).map { SmartShift(feature: $0, enhanced: false) }
    }

    @MainActor
    func read(from device: HIDPPDevice) async throws -> WheelState {
        let reply = try await device.call(feature, function: enhanced ? 1 : 0)
        return WheelState(mode: reply[0], autoDisengage: reply[1])
    }

    /// The third byte (default speed, or ratchet force) stays 0: unchanged.
    @MainActor
    func writeRequest(_ state: WheelState, to device: HIDPPDevice) -> HIDPPReport {
        device.request(feature, function: enhanced ? 2 : 1, params: [state.mode, state.autoDisengage, 0])
    }

    @MainActor
    func write(_ state: WheelState, to device: HIDPPDevice) async throws {
        _ = try await device.channel.request(writeRequest(state, to: device))
    }
}

/// What keeping the wheel in ratchet asks for, given what the wheel says now.
struct RatchetStep: Equatable {
    /// To send to the wheel; nil when it already is as wanted.
    let write: WheelState?
    /// What to give back when the toggle or the module goes off.
    let original: WheelState?

    static func deciding(current: WheelState, keep: Bool, original: WheelState?) -> RatchetStep {
        if keep {
            guard !current.isAlwaysRatchet else { return RatchetStep(write: nil, original: original) }
            return RatchetStep(write: .alwaysRatchet, original: current)
        }
        return RatchetStep(write: original == current ? nil : original, original: nil)
    }
}
