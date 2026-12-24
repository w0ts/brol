import Foundation

/// The summary of the weekly audit of what the backups skip: `2026-12-21 09:41 gaps=1 … report=/path`.
struct ExcludeAudit: Equatable, Sendable {
    /// The audit is weekly; after this it probably no longer runs.
    static let maxAge: TimeInterval = 10 * 24 * 3600

    let gaps: Int
    let report: String?
    let written: Date

    init?(summary: String, written: Date) {
        guard let gaps = summary.firstMatch(of: /gaps=(\d+)/).flatMap({ Int($0.1) }) else { return nil }
        self.gaps = gaps
        self.written = written
        report = summary.firstMatch(of: /report=(.+)/).map { $0.1.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// `open`: the gaps left now, when they are known; the summary only has the number at the time of the audit.
    func finding(now: Date, open: [ExcludeGap]?) -> Finding {
        let isOld = now.timeIntervalSince(written) > Self.maxAge
        let gaps = open?.count ?? gaps
        let count = open.map(ExcludeGap.summary)
            ?? (gaps == 0 ? "nothing to exclude" : "\(gaps) \(gaps == 1 ? "path" : "paths") to exclude")
        let detail = isOld ? "last run \(Age.text(since: written, now: now))" : count
        return Finding(id: "audit", name: "Excludes", level: isOld || gaps > 0 ? .notice : .good, detail: detail)
    }
}
