import Foundation

/// The result of one check: one line in the menu.
struct Finding: Equatable, Sendable, Identifiable {
    enum Level: Equatable, Sendable, CaseIterable {
        case good
        case busy
        /// Could not be checked, which is not a failed backup.
        case unknown
        /// Worth a look, not worth a notification.
        case notice
        case problem
    }

    let id: String
    let name: String
    let level: Level
    let detail: String
    /// Which problem it is, whatever the text says about hours and days.
    var kind = ""

    var line: String {
        let mark = switch level {
        case .good: "✓"
        case .busy: "↻"
        case .unknown: "?"
        case .notice: "•"
        case .problem: "⚠︎"
        }
        return "\(mark) \(name): \(detail)"
    }

    var alertKey: String { "\(id):\(kind)" }
}

extension [Finding] {
    /// Problems on top, what is fine last; otherwise in the order of the checks.
    var worstFirst: [Finding] {
        [Finding.Level.problem, .unknown, .notice, .busy, .good].flatMap { level in filter { $0.level == level } }
    }
}

enum Age {
    static func text(since date: Date, now: Date) -> String {
        let minutes = Int(max(0, now.timeIntervalSince(date)) / 60)
        switch minutes {
        case ..<60: return "\(minutes) min ago"
        case ..<(48 * 60): return "\(minutes / 60) h ago"
        default: return "\(minutes / (24 * 60)) days ago"
        }
    }

    static func hours(since date: Date, now: Date) -> Double {
        now.timeIntervalSince(date) / 3600
    }
}
