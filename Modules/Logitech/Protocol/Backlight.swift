/// Keyboard backlight, `0x1982`. Byte layout ported from OpenLogi's `openlogi-hidpp` (see Logitech-NOTICE.txt).
/// Multi-byte fields are little-endian.
struct BacklightState: Equatable, Sendable {
    static let feature: UInt16 = 0x1982
    private static let automaticMode: UInt8 = 1
    private static let temporaryManualMode: UInt8 = 2
    private static let manualMode: UInt8 = 3
    private static let modeMask: UInt8 = 0b11 << 3

    /// getBacklightConfig, as read; a change writes the rest of it back untouched.
    let config: [UInt8]
    /// Brightness steps the keyboard has, and the one it is on (getBacklightInfo).
    let levels: Int
    let currentLevel: Int
    let version: UInt8

    init(config: [UInt8], info: [UInt8], version: UInt8) {
        self.config = config
        levels = Int(info[0])
        currentLevel = Int(info[1])
        self.version = version
    }

    var isOn: Bool { config[0] & 1 != 0 }
    private var mode: UInt8 { (config[1] & Self.modeMask) >> 3 }
    private var supports: UInt8 { config[2] }
    var isAutomatic: Bool { mode == Self.automaticMode || mode == Self.temporaryManualMode }
    private var supportsManual: Bool { supports & (1 << 5) != 0 }
    var supportsAutomatic: Bool { supportsManual && supports & (1 << 3) != 0 }
    var supportsLevel: Bool { supportsManual && version >= 3 && levels > 1 }

    /// The level to show: the stored manual one when manual, what the sensor chose otherwise.
    var level: Int { mode == Self.manualMode ? Int(config[5]) : currentLevel }

    enum Change: Equatable, Sendable {
        case on(Bool)
        case automatic(Bool)
        case level(Int)
    }

    /// setBacklightConfig's parameters: enabled, options, effect (0xff: unchanged), level, four durations.
    func request(for change: Change) -> [UInt8] {
        var enabled = config[0] & 1
        var options = config[1]
        var level = config[5]
        let writableMode = isAutomatic ? Self.automaticMode : mode
        options = (options & ~Self.modeMask) | (writableMode << 3)
        switch change {
        case let .on(on):
            enabled = on ? 1 : 0
        case .automatic(true):
            options = (options & ~Self.modeMask) | (Self.automaticMode << 3)
        case .automatic(false):
            options |= Self.manualMode << 3
            level = UInt8(currentLevel)
        case let .level(wanted):
            options |= Self.manualMode << 3
            level = UInt8(min(max(wanted, 0), max(levels - 1, 0)))
        }
        return [enabled, options, 0xff, level] + config[6..<14]
    }

    @MainActor
    static func read(from device: HIDPPDevice) async throws -> BacklightState? {
        guard let feature = try await device.feature(Self.feature) else { return nil }
        let config = try await device.call(feature, function: 0)
        let info = try await device.call(feature, function: 2)
        return BacklightState(config: config, info: info, version: feature.version)
    }

    /// Writes the change and returns what the keyboard then reports.
    @MainActor
    static func apply(_ change: Change, to device: HIDPPDevice) async throws -> BacklightState? {
        guard let feature = try await device.feature(Self.feature),
              let state = try await read(from: device) else { return nil }
        try await device.call(feature, function: 1, params: state.request(for: change))
        return try await read(from: device)
    }
}
