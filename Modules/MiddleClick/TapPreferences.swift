import Foundation

/// The tap thresholds in Brol's defaults. Anything missing or out of range is brought back into range.
enum TapPreferences {
    static let durationKey = "middleclick.maxDuration"
    static let travelKey = "middleclick.maxTravel"

    static let durations = 0.15...0.6
    static let travels = 0.02...0.15

    static func settings(duration: Double?, travel: Double?) -> TapSettings {
        let standard = TapSettings()
        return TapSettings(
            maxDuration: clamp(duration ?? standard.maxDuration, to: durations),
            maxTravel: clamp(travel ?? standard.maxTravel, to: travels)
        )
    }

    static func load(from defaults: UserDefaults) -> TapSettings {
        settings(
            duration: defaults.object(forKey: durationKey) as? Double,
            travel: defaults.object(forKey: travelKey) as? Double
        )
    }

    static func save(_ settings: TapSettings, to defaults: UserDefaults) {
        defaults.set(settings.maxDuration, forKey: durationKey)
        defaults.set(settings.maxTravel, forKey: travelKey)
    }

    private static func clamp(_ value: Double, to range: ClosedRange<Double>) -> Double {
        value.isFinite ? min(max(value, range.lowerBound), range.upperBound) : range.lowerBound
    }
}
