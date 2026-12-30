import BrolKit
import Foundation
import Testing
@testable import Backups

private let now = Date(timeIntervalSince1970: 1_798_103_280)   // Thu Dec 24 2026 10:08:00 CET
private let hour: TimeInterval = 3600

struct SyncLogTests {
    private let log = """
    Tue Dec 22 15:27:23 CET 2026: [watchdog] Starting rclone sync to Drive:home
    2026/12/22 15:30:00 INFO  : some/file: Copied (new)
    Tue Dec 22 17:53:38 CET 2026: [watchdog] Network lost — stopping rclone (PID 1)
    Wed Dec 23 22:21:30 CET 2026: [watchdog] Starting rclone sync to Drive:home
    Wed Dec 23 22:54:12 CET 2026: [watchdog] rclone finished (exit 0)
    """

    private func state(_ text: String, modified: Date? = nil) -> SyncState {
        SyncState(entries: SyncLog.entries(in: text), logModified: modified, now: now)
    }

    @Test func readsTheJobsOwnLines() {
        let entries = SyncLog.entries(in: log)
        #expect(entries.map(\.event) == [.started, .interrupted, .started, .finished(exit: 0)])
        #expect(entries.last?.date == Date(timeIntervalSince1970: 1_798_062_852))
    }

    @Test func readsSummerTimeAndOneDigitDays() {
        let entries = SyncLog.entries(in: "Sun Sep  6 05:48:43 CEST 2026: [watchdog] rclone finished (exit 0)")
        #expect(entries.first?.date == Date(timeIntervalSince1970: 1_788_666_523))
    }

    @Test func aRecentSuccessIsGood() {
        let finding = state(log).finding(name: "Mac", maxAgeHours: 36, now: now)
        #expect(finding.level == .good)
        #expect(finding.detail == "11 h ago")
    }

    @Test func aManualRunCountsToo() {
        let manual = "Thu Dec 24 09:08:00 CET 2026: Backup finished (exit 0)"
        #expect(state(log + "\n" + manual).lastSuccess == now.addingTimeInterval(-hour))
    }

    @Test func anOldSuccessIsAProblemEvenWhileRunning() {
        let running = log + "\nThu Dec 24 10:00:00 CET 2026: [watchdog] Starting rclone sync to Drive:home"
        #expect(state(running, modified: now).finding(name: "Mac", maxAgeHours: 36, now: now).level == .busy)
        #expect(state(running, modified: now).finding(name: "Mac", maxAgeHours: 5, now: now).level == .problem)
    }

    @Test func aStartWithAQuietLogIsNotRunning() {
        let started = "Thu Dec 24 08:00:00 CET 2026: [watchdog] Starting rclone sync to Drive:home"
        #expect(!state(started, modified: now.addingTimeInterval(-hour)).isRunning)
    }

    @Test func missingDiskAccessIsAProblem() {
        let blocked = log + "\nThu Dec 24 10:00:00 CET 2026: [watchdog] ERROR: rclone has no Full Disk Access — skipping sync"
        #expect(state(blocked).hasDiskAccess == false)
        #expect(state(blocked).finding(name: "Mac", maxAgeHours: 36, now: now).level == .problem)
    }

    @Test func aJobThatRefusesOrDiesAtOnceIsNoticed() {
        let refused = log + "\nThu Dec 24 10:00:00 CET 2026: [watchdog] ERROR: exclude file x missing — refusing to sync"
        #expect(state(refused).finding(name: "Mac", maxAgeHours: 36, now: now).level == .problem)
        let died = log + "\nThu Dec 24 10:00:00 CET 2026: [watchdog] ERROR: rclone exited immediately (exit 1) — check config"
        #expect(state(died, modified: now).finding(name: "Mac", maxAgeHours: 36, now: now).level == .notice)
    }

    @Test func anEmptyLogIsAProblem() {
        #expect(state("").finding(name: "Mac", maxAgeHours: 36, now: now).level == .problem)
    }

    @Test func metricsKeepTheirSeries() {
        let config = BackupsConfig.Metrics(urls: [], ageSeries: "age,host=mac", accessSeries: "fda,host=mac")
        #expect(Metrics.body(for: state(log), config, now: now)
            == "fda,host=mac value=1 1798103280\nage,host=mac value=11.23 1798103280")
        #expect(Metrics.body(for: state(""), config, now: now).isEmpty)
    }
}

struct TimeMachineTests {
    private func state(last: Date?, automatic: Bool = true) throws -> TimeMachineState {
        let root: [String: Any] = [
            "AutoBackup": automatic, "AutoBackupInterval": 604_800,
            "Destinations": [["SnapshotDates": last.map { [$0.addingTimeInterval(-9 * 24 * hour), $0] } ?? []]],
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: root, format: .binary, options: 0)
        return try #require(TimeMachineState(plist: data))
    }

    @Test func weeklyBackupsMayBeAWeekOld() throws {
        #expect(try state(last: now.addingTimeInterval(-6 * 24 * hour)).finding(now: now).level == .good)
        #expect(try state(last: now.addingTimeInterval(-11 * 24 * hour)).finding(now: now).level == .problem)
    }

    @Test func noBackupOrNoScheduleIsAProblem() throws {
        #expect(try state(last: nil).finding(now: now).level == .problem)
        #expect(try state(last: now, automatic: false).finding(now: now).level == .problem)
        #expect(TimeMachineState(plist: Data("x".utf8)) == nil)
    }
}

struct ServerCheckTests {
    private let server = BackupsConfig.Server(name: "attic", host: "a", jump: "hop")

    private func finding(_ output: String, status: Int32 = 0) -> Finding {
        ServerCheck.finding(for: server, CommandResult(status: status, output: output))
    }

    @Test func onlyTicksIsGood() {
        let good = finding("\n  \u{1B}[32m✓ Backup\u{1B}[0m  last completed 6h ago\n", status: 1)
        #expect(good.level == .good)
        #expect(good.detail == "Backup last completed 6h ago")
    }

    @Test func anyOtherLineIsAProblem() {
        let bad = finding("✓ Disk\n  \u{1B}[1;31m✗ Backup\u{1B}[0m  last completed 1d ago — check!\n")
        #expect(bad.level == .problem)
        #expect(bad.detail == "Backup last completed 1d ago — check!")
    }

    @Test func silenceAndFailuresAreProblems() {
        #expect(finding("").level == .problem)
        #expect(finding("", status: 255).detail == "unreachable")
    }

    @Test func goesThroughTheJumpHost() {
        let arguments = ServerCheck.arguments(for: server, command: "check")
        #expect(arguments.suffix(5) == ["-J", "hop", "--", "a", "check"])
    }
}

struct AlertPolicyTests {
    private func server(_ level: Finding.Level, _ detail: String = "", kind: String = "Backup") -> Finding {
        Finding(id: "server.attic", name: "attic", level: level, detail: detail, kind: kind)
    }

    private var told: AlertPolicy { AlertPolicy().telling([server(.problem)], now: now) }

    @Test func tellsOnceThenDaily() {
        #expect(AlertPolicy().observing([server(.problem)], now: now).tell.count == 1)
        #expect(told.observing([server(.problem, "2 days")], now: now + hour).tell.isEmpty)
        #expect(told.observing([server(.problem)], now: now + 25 * hour).tell.count == 1)
        #expect(told.observing([server(.problem, kind: "Disk")], now: now + hour).tell.count == 1)
    }

    @Test func whatWasNotShownIsTriedAgain() {
        let kept = AlertPolicy().observing([server(.problem)], now: now).kept
        #expect(kept.telling([], now: now).observing([server(.problem)], now: now + 60).tell.count == 1)
    }

    @Test func aSolvedProblemIsToldAgainButAnUnknownOneIsNot() {
        let solved = told.observing([server(.good)], now: now).kept
        #expect(solved.observing([server(.problem)], now: now + hour).tell.count == 1)
        let away = told.observing([server(.unknown)], now: now).kept
        #expect(away.observing([server(.problem)], now: now + hour).tell.isEmpty)
    }

    @Test func aLateSyncIsOneProblemWhateverItDoes() {
        let start = "Mon Dec 21 02:00:00 CET 2026: [watchdog] rclone finished (exit 0)\n"
        let ends = ["Starting rclone sync to x", "rclone finished (exit 1)", "Network lost — stopping rclone (PID 1)"]
        let keys = ends.map { end in
            let entries = SyncLog.entries(in: start + "Thu Dec 24 10:00:00 CET 2026: [watchdog] " + end)
            return SyncState(entries: entries, logModified: now, now: now)
                .finding(name: "Mac", maxAgeHours: 36, now: now).alertKey
        }
        #expect(Set(keys) == ["sync:late"])
    }
}

struct ServerBoardTests {
    private let servers = [BackupsConfig.Server(name: "attic", host: "a"), .init(name: "shed", host: "s")]
    private let good = CommandResult(status: 0, output: "✓ Backup")
    private let gone = CommandResult(status: 255)

    private func levels(_ board: ServerBoard) -> [Finding.Level] { board.findings(for: servers).map(\.level) }

    @Test func oneMissIsTriedAgainBeforeItIsAProblem() {
        let first = ServerBoard().adding([(servers[0], good), (servers[1], gone)], of: 2, now: now)
        #expect(levels(first) == [.good, .unknown])
        #expect(first.due(servers, now: now + 300).map(\.name) == ["shed"])
        #expect(levels(first.adding([(servers[1], gone)], of: 2, now: now + 300)) == [.good, .problem])
        #expect(levels(first.adding([(servers[1], good)], of: 2, now: now + 300)) == [.good, .good])
    }

    @Test func silenceFromAllIsAProblemAfterADay() {
        let all = servers.map { ($0, gone) }
        let offline = ServerBoard().adding(all, of: 2, now: now).adding(all, of: 2, now: now + 300)
        #expect(levels(offline) == [.unknown, .unknown])
        let relaunched = ServerBoard(silentSince: offline.silentSince)
        #expect(levels(relaunched.adding(all, of: 2, now: now + 25 * hour)) == [.problem, .problem])
    }
}

struct CommandRunnerTests {
    @Test func aHungToolIsEndedEvenWhenItIgnoresTheRequest() async throws {
        let began = Date()
        let result = try await CommandRunner.run("/bin/sh", ["-c", "trap '' TERM; echo hi; while :; do sleep 1; done"], timeout: 0.5)
        #expect(result.timedOut)
        #expect(result.output == "hi\n")
        #expect(Date().timeIntervalSince(began) < 10)
    }

    @Test func cancellingEndsTheTool() async throws {
        let began = Date()
        let task = Task { try await CommandRunner.run("/bin/sleep", ["30"], timeout: 60) }
        try await Task.sleep(for: .milliseconds(300))
        task.cancel()
        _ = try? await task.value
        #expect(Date().timeIntervalSince(began) < 10)
    }
}

struct ConfigAndAuditTests {
    @Test func configSurvivesItsFileAndABrokenFileIsAnError() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("brol-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: file) }
        #expect(try BackupsConfig.load(from: file) == BackupsConfig())
        var config = BackupsConfig()
        config.servers = [.init(name: "attic", host: "a"), .init(name: "shed", host: "s", jump: "a")]
        try config.save(to: file)
        #expect(try BackupsConfig.load(from: file) == config)
        try Data("{".utf8).write(to: file)
        #expect(throws: (any Error).self) { try BackupsConfig.load(from: file) }
    }

    @Test func auditGapsAndAge() throws {
        let summary = "2026-12-21 09:41 gaps=1 rclone=0 review=7 report=/tmp/latest.md\n"
        let audit = try #require(ExcludeAudit(summary: summary, written: now))
        #expect(audit.report == "/tmp/latest.md")
        #expect(audit.finding(now: now, open: nil).detail == "1 path to exclude")
        #expect(audit.finding(now: now, open: nil).level == .notice)
        #expect(audit.finding(now: now + 11 * 24 * hour, open: nil).detail == "last run 11 days ago")
        #expect(audit.finding(now: now, open: []).level == .good)
        #expect(ExcludeAudit(summary: "nothing", written: now) == nil)
    }
}

struct FindingOrderTests {
    @Test func problemsComeFirstAndNothingIsLeftOut() {
        let findings = (Finding.Level.allCases + Finding.Level.allCases).enumerated().map { index, level in
            Finding(id: "\(index)", name: "", level: level, detail: "")
        }
        let sorted = findings.worstFirst
        #expect(sorted.map(\.level).prefix(2) == [.problem, .problem])
        #expect(sorted.map(\.level).suffix(2) == [.good, .good])
        #expect(sorted.count == findings.count)
        #expect(sorted.first?.id == "4")
    }
}
