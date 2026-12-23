/// What a device is, for its row and icon.
enum DeviceKind: Equatable, Sendable {
    case keyboard, mouse, other

    /// The device-type nibble of the receiver's HID++ 1.0 tables and arrival notifications.
    init(receiverType: UInt8) {
        switch receiverType & 0x0f {
        case 1, 3: self = .keyboard
        case 2, 8, 9: self = .mouse
        default: self = .other
        }
    }

    /// `0x0005` getDeviceType.
    init(featureType: UInt8) {
        switch featureType {
        case 0, 2: self = .keyboard
        case 3, 4, 5: self = .mouse
        default: self = .other
        }
    }
}

/// `0x0005` device name and type: what a directly connected device calls itself.
enum DeviceName {
    static let feature: UInt16 = 0x0005

    @MainActor
    static func read(from device: HIDPPDevice) async throws -> (name: String, kind: DeviceKind)? {
        guard let feature = try await device.feature(Self.feature) else { return nil }
        let length = Int(try await device.call(feature, function: 0)[0])
        var bytes: [UInt8] = []
        while bytes.count < length {
            let chunk = try await device.call(feature, function: 1, params: [UInt8(bytes.count)])
            bytes += chunk.prefix(length - bytes.count)
        }
        let type = try await device.call(feature, function: 2)[0]
        return (String(decoding: bytes.prefix { $0 != 0 }, as: UTF8.self), DeviceKind(featureType: type))
    }
}
