import Foundation

/// InfluxDB line protocol for what only this Mac can measure.
enum Metrics {
    static func body(for state: SyncState, _ config: BackupsConfig.Metrics, now: Date) -> String {
        let time = Int(now.timeIntervalSince1970)
        let access = state.hasDiskAccess.map { $0 ? "1" : "0" }
        let age = state.lastSuccess.map {
            String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), Age.hours(since: $0, now: now))
        }
        return [(config.accessSeries, access), (config.ageSeries, age)]
            .compactMap { series, value in
                guard !series.isEmpty, let value else { return nil }
                return "\(series) value=\(value) \(time)"
            }
            .joined(separator: "\n")
    }
}
