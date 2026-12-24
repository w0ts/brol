import BrolKit
import Foundation

/// Copies of an excluded path that Syncthing leaves behind on other machines.
struct OldCopies: Codable, Equatable, Sendable, Identifiable {
    let folder: ExcludeGap.Folder
    let bytes: Int64
    var replicas: [AuditSettings.Replica]

    var id: String { folder.root + "/" + folder.relative }
}

/// Applies the user's choices to the files and tools the backups use.
struct ExcludeFixer: Sendable {
    private static let sshTimeout: TimeInterval = 30
    /// Deleting many small files on a slow disk takes its time.
    private static let deleteTimeout: TimeInterval = 900

    let settings: AuditSettings

    init(settingsFile: String) throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: settingsFile.expandingTilde))
        settings = try JSONDecoder().decode(AuditSettings.self, from: data)
    }

    /// The gaps of the last audit that are still open: it runs weekly, so what was fixed since is looked up.
    func openGaps() async throws -> [ExcludeGap] {
        let latest = URL(fileURLWithPath: settings.outputFolder).appendingPathComponent("latest.json")
        let result = try JSONDecoder().decode(AuditResult.self, from: Data(contentsOf: latest))
        var open: [ExcludeGap] = []
        for gap in result.gaps {
            let now = await stillOpen(gap)
            if now.isOpen { open.append(now) }
        }
        return open
    }

    private func stillOpen(_ gap: ExcludeGap) async -> ExcludeGap {
        var next = gap
        let isKept = (try? ExcludeRules.allowed(gap)).map(RuleFile(path: settings.allowlist).contains) ?? false
        guard !isKept else {
            next.inRclone = false
            next.inTimeMachine = false
            next.folders = []
            return next
        }
        if gap.inRclone, let rule = try? ExcludeRules.rclone(gap) {
            next.inRclone = !RuleFile(path: settings.rcloneExcludes).contains(rule)
        }
        if gap.inTimeMachine {
            let answer = try? await CommandRunner.run("/usr/bin/tmutil", ["isexcluded", gap.path], timeout: 15)
            next.inTimeMachine = answer?.output.contains("[Excluded]") != true
        }
        next.folders = gap.folders.filter { folder in
            (try? ExcludeRules.syncthing(folder)).map { !Self.ignoreFile(of: folder).contains($0) } ?? true
        }
        return next
    }

    /// Stops the audit from reporting the path; nothing else changes.
    func keep(_ gap: ExcludeGap) throws {
        try RuleFile(path: settings.allowlist).add(ExcludeRules.allowed(gap), creating: true)
    }

    /// Each tool on its own, so that a problem with one does not hold back the others. Returns the problems.
    /// `remember` gets the copies on other machines as soon as they are left behind.
    func exclude(_ gap: ExcludeGap, remember: @MainActor (OldCopies) -> Void) async -> [String] {
        var problems: [String] = []
        if gap.inRclone {
            do {
                // Never created: with an empty exclude list the sync would upload everything.
                try RuleFile(path: settings.rcloneExcludes).add(ExcludeRules.rclone(gap), creating: false)
            } catch { problems.append("rclone: \(error.localizedDescription)") }
        }
        if gap.inTimeMachine {
            do {
                let result = try await CommandRunner.run("/usr/bin/tmutil", ["addexclusion", gap.path], timeout: 30)
                if result.status != 0 { throw ExcludeError.toolFailed("tmutil refused (\(result.status))") }
            } catch { problems.append("Time Machine: \(error.localizedDescription)") }
        }
        for folder in gap.folders {
            do { problems += try await ignore(folder, bytes: gap.bytes, remember) } catch {
                problems.append(error.localizedDescription)
            }
        }
        return problems
    }

    /// Everything that can fail beforehand does so before the rule is written: with the rule the gap counts as closed.
    private func ignore(
        _ folder: ExcludeGap.Folder, bytes: Int64, _ remember: @MainActor (OldCopies) -> Void
    ) async throws -> [String] {
        let rule = try ExcludeRules.syncthing(folder)
        let syncthing = try Syncthing(config: settings.syncthingConfig)
        let replicas = settings.replicas[try syncthing.id(of: folder)] ?? []
        try await syncthing.refuseExceptions(in: folder)
        try Self.ignoreFile(of: folder).add(rule, creating: true)
        if !replicas.isEmpty { await remember(OldCopies(folder: folder, bytes: bytes, replicas: replicas)) }
        var problems: [String] = []
        for replica in replicas {
            do { try await Self.ssh(replica, ExcludeRules.remoteIgnore(rule, in: replica), Self.sshTimeout) } catch {
                problems.append(error.localizedDescription)
            }
        }
        do {
            try await syncthing.rescan(folder)
            if try await !syncthing.ignores(folder) { problems.append("Syncthing has not picked up the rule yet") }
        } catch { problems.append(error.localizedDescription) }
        return problems
    }

    /// Deletes the copies, and returns what is left of them. Only once Syncthing here ignores the path: until then
    /// a deletion elsewhere could travel back to this Mac.
    func delete(_ copies: OldCopies) async throws -> (left: OldCopies?, problems: [String]) {
        let syncthing = try Syncthing(config: settings.syncthingConfig)
        let rule = try ExcludeRules.syncthing(copies.folder)
        guard Self.ignoreFile(of: copies.folder).contains(rule) else { throw ExcludeError.notIgnored }
        try await syncthing.refuseExceptions(in: copies.folder)
        try await syncthing.rescan(copies.folder)
        guard try await syncthing.ignores(copies.folder) else { throw ExcludeError.notIgnored }
        var left: [AuditSettings.Replica] = []
        var problems: [String] = []
        for replica in copies.replicas {
            do {
                // The rule first, or the replicas fetch the path from each other again.
                try await Self.ssh(replica, ExcludeRules.remoteIgnore(rule, in: replica), Self.sshTimeout)
                try await Self.ssh(replica, ExcludeRules.remoteDelete(copies.folder.relative, in: replica), Self.deleteTimeout)
            } catch {
                left.append(replica)
                problems.append(error.localizedDescription)
            }
        }
        var rest = copies
        rest.replicas = left
        return (left.isEmpty ? nil : rest, problems)
    }

    private static func ignoreFile(of folder: ExcludeGap.Folder) -> RuleFile {
        RuleFile(path: folder.root.expandingTilde + "/.stignore")
    }

    private static func ssh(_ replica: AuditSettings.Replica, _ command: String, _ timeout: TimeInterval) async throws {
        let server = BackupsConfig.Server(name: replica.name, host: replica.ssh)
        let arguments = ServerCheck.arguments(for: server, command: ExcludeRules.transportable(command))
        let result = try await CommandRunner.run("/usr/bin/ssh", arguments, timeout: timeout)
        if ServerCheck.isUnreachable(result) { throw ExcludeError.toolFailed("\(replica.name) cannot be reached") }
        guard result.status != 0 else { return }
        let why = ExcludeRules.Refusal(rawValue: result.status)?.reason ?? "it refused (\(result.status))"
        throw ExcludeError.toolFailed("\(replica.name): \(why)")
    }
}
