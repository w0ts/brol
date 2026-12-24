import Foundation

/// The lines a sync job writes in its log, between rclone's own:
/// `Wed Dec 23 22:54:12 CET 2026: [watchdog] rclone finished (exit 0)`.
enum SyncLog {
    enum Event: Equatable, Sendable {
        case started
        case finished(exit: Int)
        case interrupted
        case noDiskAccess
        /// The job would not even start rclone.
        case refused
    }

    struct Entry: Equatable, Sendable {
        let date: Date
        let event: Event
    }

    static func entries(in text: String) -> [Entry] {
        let parser = LogDate()
        return text.split(separator: "\n").compactMap { entry(in: $0, parser) }
    }

    private static func entry(in line: Substring, _ parser: LogDate) -> Entry? {
        // rclone's lines start with a digit; there can be hundreds of thousands of them.
        guard line.first?.isLetter == true, let event = event(in: line) else { return nil }
        let words = line.split(separator: " ", maxSplits: 6, omittingEmptySubsequences: true)
        guard words.count == 7, words[5].hasSuffix(":"), let date = parser.date(from: words) else { return nil }
        return Entry(date: date, event: event)
    }

    private static func event(in line: Substring) -> Event? {
        if line.contains(": Starting backup") || line.contains("Starting rclone sync") { return .started }
        if line.contains("Network lost") { return .interrupted }
        if line.contains("no Full Disk Access") { return .noDiskAccess }
        if line.contains("refusing to sync") || line.contains("rclone not found") { return .refused }
        guard let match = line.firstMatch(of: /(?:rclone finished|rclone exited immediately|Backup finished) \(exit (\d+)\)/) else { return nil }
        return Int(match.1).map { .finished(exit: $0) }
    }
}

/// `date`'s own format. The zone is a word such as CEST, which is kept when macOS knows it.
private struct LogDate {
    private let formatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "MMM d HH:mm:ss yyyy"
        return formatter
    }()

    func date(from words: [Substring]) -> Date? {
        formatter.timeZone = TimeZone(abbreviation: String(words[4])) ?? .current
        return formatter.date(from: "\(words[1]) \(words[2]) \(words[3]) \(words[5].dropLast())")
    }
}

/// What the log says about the sync now.
struct SyncState: Equatable, Sendable {
    /// rclone writes its statistics every five minutes, so a quiet log means nothing is running any more.
    static let quiet: TimeInterval = 15 * 60

    var lastSuccess: Date?
    var latest: SyncLog.Entry?
    var isRunning = false

    init(entries: [SyncLog.Entry], logModified: Date?, now: Date) {
        lastSuccess = entries.last { $0.event == .finished(exit: 0) }?.date
        latest = entries.last
        isRunning = latest?.event == .started
            && logModified.map { now.timeIntervalSince($0) < Self.quiet } ?? false
    }

    /// nil when the log does not tell.
    var hasDiskAccess: Bool? {
        switch latest?.event {
        case .noDiskAccess: false
        case .finished, .started, .interrupted: true
        case .refused, nil: nil
        }
    }

    func finding(name: String, maxAgeHours: Int, now: Date) -> Finding {
        func result(_ level: Finding.Level, _ detail: String, _ kind: String = "") -> Finding {
            Finding(id: "sync", name: name, level: level, detail: detail, kind: kind)
        }
        let last = lastSuccess.map { Age.text(since: $0, now: now) } ?? "never"
        if hasDiskAccess == false { return result(.problem, "blocked, no Full Disk Access (last OK \(last))", "access") }
        if latest?.event == .refused { return result(.problem, "the job refuses to run, see its log (last OK \(last))", "refused") }
        let isLate = lastSuccess.map { Age.hours(since: $0, now: now) > Double(maxAgeHours) } ?? true
        // A sync that always starts and never succeeds must not hide behind "running".
        if isLate { return result(.problem, "last OK \(last)" + (isRunning ? ", running now" : failure), "late") }
        return isRunning ? result(.busy, "running (last OK \(last))") : result(failure.isEmpty ? .good : .notice, last + failure)
    }

    private var failure: String {
        guard case .finished(let exit)? = latest?.event, exit != 0 else { return "" }
        return ", last run failed (exit \(exit))"
    }
}
