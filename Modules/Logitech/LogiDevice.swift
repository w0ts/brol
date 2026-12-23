/// One device as the pane and the menu show it.
struct LogiDevice: Equatable, Sendable, Identifiable {
    /// Where it is: a receiver's slot, or its own connection (Bluetooth, cable).
    enum Place: Equatable, Sendable {
        case receiver(link: String, slot: UInt8)
        case direct(link: String)

        var link: String {
            switch self {
            case let .receiver(link, _), let .direct(link): link
            }
        }

        var index: UInt8 {
            switch self {
            case let .receiver(_, slot): slot
            case .direct: HIDPPDevice.directIndex
            }
        }
    }

    let place: Place
    let name: String
    let kind: DeviceKind
    var isOnline: Bool
    var battery: BatteryReading?
    var backlight: BacklightState?
    var wheel: WheelState?
    /// Where the device's `0x1d4b` feature sits: its events say the device reconnected and lost its settings.
    var reconnectIndex: UInt8?

    var id: String {
        switch place {
        case let .receiver(link, slot): "\(link)#\(slot)"
        case let .direct(link): link
        }
    }

    var isPaired: Bool {
        if case .receiver = place { true } else { false }
    }

    var batteryText: String {
        guard isOnline else { return "asleep or off" }
        guard let battery else { return "battery unknown" }
        let level = battery.percent.map { "\($0) %" }
        return switch (level, battery.charging) {
        case let (level?, true): "\(level), charging"
        case let (level?, false): level
        case (nil, true): "charging"
        case (nil, false): "battery unknown"
        }
    }
}
