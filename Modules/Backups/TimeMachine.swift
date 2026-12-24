import Foundation

/// Time Machine's own record of its backups; readable without its disk being there.
struct TimeMachineState: Equatable, Sendable {
    static let preferences = "/Library/Preferences/com.apple.TimeMachine.plist"
    /// How late a scheduled backup may be: its disk is only within reach at home.
    static let grace: TimeInterval = 3 * 24 * 3600
    private static let hourly: TimeInterval = 3600

    var isAutomatic = false
    var interval = Self.hourly
    var hasDestination = false
    var lastBackup: Date?

    init?(plist data: Data) {
        guard let root = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
        else { return nil }
        let destinations = root["Destinations"] as? [[String: Any]] ?? []
        isAutomatic = root["AutoBackup"] as? Bool ?? false
        interval = (root["AutoBackupInterval"] as? NSNumber)?.doubleValue ?? Self.hourly
        hasDestination = !destinations.isEmpty
        lastBackup = destinations.flatMap { $0["SnapshotDates"] as? [Date] ?? [] }.max()
    }

    func finding(now: Date) -> Finding {
        func result(_ level: Finding.Level, _ detail: String, _ kind: String = "") -> Finding {
            Finding(id: "timemachine", name: "Time Machine", level: level, detail: detail, kind: kind)
        }
        guard hasDestination else { return result(.problem, "no backup disk set up", "disk") }
        guard let lastBackup else { return result(.problem, "no backup yet", "late") }
        let age = Age.text(since: lastBackup, now: now)
        guard isAutomatic else { return result(.problem, "automatic backups are off (last \(age))", "off") }
        let isLate = now.timeIntervalSince(lastBackup) > interval + Self.grace
        return result(isLate ? .problem : .good, isLate ? "last backup \(age)" : age, "late")
    }
}
