import Foundation

/// The checks that only read files of this Mac.
struct LocalChecks: Equatable, Sendable {
    var findings: [Finding] = []
    var sync: SyncState?
    var auditReport: String?
    /// nil: not known, or nothing to fix them with.
    var gaps: [ExcludeGap]?
    /// macOS keeps Time Machine's record from apps without Full Disk Access.
    var needsDiskAccess = false

    /// Not on the main actor: the sync log can be large.
    @concurrent
    static func run(_ config: BackupsConfig, now: Date) async -> LocalChecks {
        var checks = LocalChecks()
        if !config.sync.log.isEmpty { checks.addSync(config.sync, now) }
        if config.timeMachine { checks.addTimeMachine(now) }
        if !config.syncthing.isEmpty { checks.findings.append(await Syncthing.finding(config: config.syncthing)) }
        if !config.auditSettings.isEmpty {
            checks.gaps = try? await ExcludeFixer(settingsFile: config.auditSettings).openGaps()
        }
        if !config.auditSummary.isEmpty { checks.addAudit(config.auditSummary, now) }
        return checks
    }

    private mutating func addSync(_ config: BackupsConfig.Sync, _ now: Date) {
        do {
            let log = URL(fileURLWithPath: config.log.expandingTilde)
            let modified = try log.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            let state = SyncState(entries: try LogTail.entries(of: log), logModified: modified, now: now)
            sync = state
            findings.append(state.finding(name: config.name, maxAgeHours: config.maxAgeHours, now: now))
        } catch {
            let detail = "its log cannot be read"
            findings.append(Finding(id: "sync", name: config.name, level: .problem, detail: detail, kind: "log"))
        }
    }

    private mutating func addTimeMachine(_ now: Date) {
        let data = try? Data(contentsOf: URL(fileURLWithPath: TimeMachineState.preferences))
        let state = data.flatMap(TimeMachineState.init(plist:))
        needsDiskAccess = state == nil
        // A problem: otherwise it would go unwatched without a word.
        findings.append(state?.finding(now: now) ?? Finding(
            id: "timemachine", name: "Time Machine", level: .problem,
            detail: "Brol needs Full Disk Access to see it", kind: "access"
        ))
    }

    private mutating func addAudit(_ path: String, _ now: Date) {
        let file = URL(fileURLWithPath: path.expandingTilde)
        guard let text = try? String(contentsOf: file, encoding: .utf8),
              let written = try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate,
              let audit = ExcludeAudit(summary: text, written: written) else {
            findings.append(Finding(id: "audit", name: "Excludes", level: .notice, detail: "no audit result"))
            return
        }
        auditReport = audit.report
        findings.append(audit.finding(now: now, open: gaps))
    }
}

/// Reads a log from its end, further back only while no successful run was found.
enum LogTail {
    private static let first: UInt64 = 256 * 1024
    private static let limit: UInt64 = 16 * 1024 * 1024

    static func entries(of log: URL) throws -> [SyncLog.Entry] {
        let file = try FileHandle(forReadingFrom: log)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        var window = first
        while true {
            let start = size > window ? size - window : 0
            try file.seek(toOffset: start)
            let text = String(decoding: try file.readToEnd() ?? Data(), as: UTF8.self)
            let entries = SyncLog.entries(in: text)
            let isEnough = entries.contains { $0.event == .finished(exit: 0) }
            if isEnough || start == 0 || window >= limit { return entries }
            window *= 4
        }
    }
}
