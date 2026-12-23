/// Warn once per discharge: again only after the device was charged or rose well above the threshold.
struct LowBatteryPolicy: Equatable, Sendable {
    private static let margin = 5
    var warned: Set<String> = []

    func observing(_ id: String, _ reading: BatteryReading, threshold: Int) -> (next: LowBatteryPolicy, warn: Bool) {
        if reading.charging { return (LowBatteryPolicy(warned: warned.subtracting([id])), false) }
        guard let percent = reading.percent else { return (self, false) }
        if percent > threshold + Self.margin { return (LowBatteryPolicy(warned: warned.subtracting([id])), false) }
        guard percent <= threshold, !warned.contains(id) else { return (self, false) }
        return (LowBatteryPolicy(warned: warned.union([id])), true)
    }
}
