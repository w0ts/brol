import Foundation

/// Tell about a problem when it appears, then once a day while it lasts.
struct AlertPolicy: Codable, Equatable, Sendable {
    static let reminder: TimeInterval = 24 * 3600
    var told: [String: Date] = [:]

    func observing(_ findings: [Finding], now: Date) -> (kept: AlertPolicy, tell: [Finding]) {
        let problems = findings.filter { $0.level == .problem }
        let tell = problems.filter { problem in
            told[problem.alertKey].map { now.timeIntervalSince($0) >= Self.reminder } ?? true
        }
        // What could not be checked keeps its place, so that a trip offline does not repeat every alert.
        let unknown = findings.filter { $0.level == .unknown }.map { $0.id + ":" }
        let kept = told.filter { key, _ in
            problems.contains { $0.alertKey == key } || unknown.contains { key.hasPrefix($0) }
        }
        return (AlertPolicy(told: kept), tell)
    }

    /// Only for what was really shown: anything else is tried again at the next check.
    func telling(_ shown: [Finding], now: Date) -> AlertPolicy {
        AlertPolicy(told: told.merging(shown.map { ($0.alertKey, now) }) { $1 })
    }
}
