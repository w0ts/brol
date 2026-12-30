import BrolKit
import Foundation
import Observation
import os

private let log = Logger(subsystem: "io.github.w0ts.brol", category: "Backups")

/// Runs the checks on their schedule and keeps the last results.
@MainActor
@Observable
final class BackupsEngine {
    private static let localPeriod = Duration.seconds(5 * 60)
    private static let metricsPeriod: TimeInterval = 3600
    private static let sshTimeout: TimeInterval = 60
    /// The sync job looks at the network and its disk access before it writes its first line.
    private static let syncStart = Duration.seconds(15)
    private static let policyKey = "backups.alerts"
    private static let silenceKey = "backups.serversSilentSince"

    private(set) var config: BackupsConfig
    private(set) var local = LocalChecks()
    private(set) var board: ServerBoard
    /// macOS took none of the last notifications: they are switched off for Brol.
    private(set) var alertsBlocked = false
    private(set) var isChecking = false
    let excludes: ExcludesModel

    @ObservationIgnored var onChange: () -> Void = {}
    /// Shows notifications and returns those that were shown.
    @ObservationIgnored var onAlert: ([Finding]) async -> [Finding] = { $0 }
    @ObservationIgnored private let file: URL
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var schedule: Task<Void, Never>?
    @ObservationIgnored private var isStopped = true
    @ObservationIgnored private var metricsSent: Date?

    var servers: [Finding] { board.findings(for: config.servers) }
    var findings: [Finding] { local.findings + servers }
    var canBackUpNow: Bool { !config.sync.job.isEmpty && local.sync?.isRunning != true }

    init(file: URL = BackupsConfig.file, defaults: UserDefaults = .standard) throws {
        config = try BackupsConfig.load(from: file)
        self.file = file
        self.defaults = defaults
        excludes = ExcludesModel(defaults: defaults)
        board = ServerBoard(silentSince: defaults.object(forKey: Self.silenceKey) as? Date)
    }

    func start() {
        isStopped = false
        excludes.settingsFile = config.auditSettings
        excludes.onFixed = { [weak self] in self?.recheck() }
        schedule?.cancel()
        // The continuous clock goes on while the Mac sleeps, so a check follows soon after it wakes.
        schedule = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await check()
                try? await Task.sleep(for: Self.localPeriod, clock: .continuous)
            }
        }
    }

    func stop() {
        isStopped = true
        schedule?.cancel()
        schedule = nil
    }

    func checkNow() {
        guard !isStopped else { return }
        board = ServerBoard(silentSince: board.silentSince)
        metricsSent = nil
        start()
    }

    /// After notifications were allowed.
    func tellAgain() {
        guard alertsBlocked, !isStopped else { return }
        start()
    }

    /// Only reads this Mac again, after something was fixed; servers keep their schedule.
    private func recheck() {
        guard !isStopped else { return }
        start()
    }

    func apply(_ next: BackupsConfig) throws {
        try next.save(to: file)
        config = next
        checkNow()
    }

    /// Restarts the sync job, which then syncs at once. Only when idle: a restart would cut off a running sync.
    func backUpNow() async throws {
        guard !isStopped else { return }
        local = await LocalChecks.run(config, now: Date())
        guard canBackUpNow else { return onChange() }
        let target = "gui/\(getuid())/\(config.sync.job)"
        let result = try await CommandRunner.run("/bin/launchctl", ["kickstart", "-k", target], timeout: 30)
        guard result.status == 0 else { throw BackupsError.jobNotStarted(config.sync.job) }
        try? await Task.sleep(for: Self.syncStart)
        checkNow()
    }

    private func check() async {
        isChecking = true
        onChange()
        let found = await LocalChecks.run(config, now: Date())
        guard !Task.isCancelled else { return }
        local = found
        excludes.show(found.gaps ?? [])
        onChange()
        await checkServersIfDue()
        guard !Task.isCancelled else { return }
        isChecking = false
        await tellProblems()
        guard !Task.isCancelled else { return }
        onChange()
        await sendMetricsIfDue()
    }

    private func checkServersIfDue() async {
        guard !config.serverCommand.isEmpty else { return }
        let results = await Self.ask(board.due(config.servers, now: Date()), command: config.serverCommand)
        guard !Task.isCancelled else { return }
        board = board.adding(results, of: config.servers.count, now: Date())
        defaults.set(board.silentSince, forKey: Self.silenceKey)
    }

    private static func ask(
        _ servers: [BackupsConfig.Server], command: String
    ) async -> [(BackupsConfig.Server, CommandResult)] {
        await withTaskGroup(of: (Int, CommandResult).self) { group in
            for (index, server) in servers.enumerated() {
                group.addTask {
                    let arguments = ServerCheck.arguments(for: server, command: command)
                    do {
                        return (index, try await CommandRunner.run("/usr/bin/ssh", arguments, timeout: sshTimeout))
                    } catch {
                        log.error("ssh did not start: \(error.localizedDescription)")
                        return (index, CommandResult(status: 255))
                    }
                }
            }
            var results: [Int: CommandResult] = [:]
            for await (index, result) in group { results[index] = result }
            return servers.enumerated().compactMap { index, server in results[index].map { (server, $0) } }
        }
    }

    private func tellProblems() async {
        let stored = defaults.data(forKey: Self.policyKey)
            .flatMap { try? JSONDecoder().decode(AlertPolicy.self, from: $0) } ?? AlertPolicy()
        let step = stored.observing(findings, now: Date())
        let shown = step.tell.isEmpty ? [] : await onAlert(step.tell)
        if !step.tell.isEmpty { alertsBlocked = shown.isEmpty }
        let next = step.kept.telling(shown, now: Date())
        guard next != stored else { return }
        do { defaults.set(try JSONEncoder().encode(next), forKey: Self.policyKey) } catch {
            log.error("alerts not stored: \(error.localizedDescription)")
        }
    }

    /// Best effort: the database is often only reachable at home.
    private func sendMetricsIfDue() async {
        guard metricsSent.map({ Date().timeIntervalSince($0) >= Self.metricsPeriod }) ?? true,
              let state = local.sync else { return }
        let body = Metrics.body(for: state, config.metrics, now: Date())
        guard !body.isEmpty else { return }
        for url in config.metrics.urls where !Task.isCancelled {
            // curl, as the app itself may not use plain http.
            let arguments = ["-sf", "-m", "8", "-X", "POST", "--data-binary", body, "--url", url]
            let result = try? await CommandRunner.run("/usr/bin/curl", arguments, timeout: 15)
            if result?.status == 0 { metricsSent = Date() } else { log.info("metrics not sent") }
        }
    }
}

enum BackupsError: LocalizedError {
    case jobNotStarted(String)

    var errorDescription: String? {
        switch self {
        case .jobNotStarted(let job): "macOS did not start the job \(job). Is it loaded?"
        }
    }
}
