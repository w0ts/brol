import Foundation

/// The module's two stored choices.
struct LogitechSettings: Equatable, Sendable {
    static let thresholds = 5...50
    private static let ratchetKey = "logitech.keepRatchet"
    private static let thresholdKey = "logitech.lowBatteryPercent"

    var keepRatchet = true
    var lowBatteryPercent = 20

    static func load(from defaults: UserDefaults) -> LogitechSettings {
        let initial = LogitechSettings()
        let keep = defaults.object(forKey: ratchetKey) as? Bool ?? initial.keepRatchet
        let percent = defaults.object(forKey: thresholdKey) as? Int ?? initial.lowBatteryPercent
        return LogitechSettings(
            keepRatchet: keep,
            lowBatteryPercent: min(max(percent, thresholds.lowerBound), thresholds.upperBound)
        )
    }

    func save(to defaults: UserDefaults) {
        defaults.set(keepRatchet, forKey: Self.ratchetKey)
        defaults.set(lowBatteryPercent, forKey: Self.thresholdKey)
    }
}
