/// Battery charge, from whichever of the two battery features the device has.
struct BatteryReading: Equatable, Sendable {
    /// nil when the device cannot tell (some report nothing while charging).
    let percent: Int?
    let charging: Bool

    static let unifiedFeature: UInt16 = 0x1004
    static let levelFeature: UInt16 = 0x1000

    /// `0x1004` getStatus: state of charge, level bits, charging status.
    static func unified(_ params: [UInt8]) -> BatteryReading {
        let approximate: [UInt8: Int] = [1: 5, 2: 20, 4: 50, 8: 90]
        let percent = params[0] > 0 ? Int(min(params[0], 100)) : approximate[params[1]]
        return BatteryReading(percent: percent, charging: [1, 2, 3, 4].contains(params[2]))
    }

    /// `0x1000` getBatteryLevelStatus: level, next level, status.
    static func level(_ params: [UInt8]) -> BatteryReading {
        let percent = params[0] > 0 ? Int(min(params[0], 100)) : nil
        return BatteryReading(percent: percent, charging: [1, 2, 3, 4].contains(params[2]))
    }

    @MainActor
    static func read(from device: HIDPPDevice) async throws -> BatteryReading? {
        if let feature = try await device.feature(unifiedFeature) {
            return unified(try await device.call(feature, function: 1))
        }
        if let feature = try await device.feature(levelFeature) {
            return level(try await device.call(feature, function: 0))
        }
        return nil
    }
}
