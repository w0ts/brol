import Foundation

/// Finds what can go, and deletes what was picked after looking at it once more.
struct Cleaner: Sendable {
    /// Smaller ones only make the list long.
    static let smallest: Int64 = 100_000_000
    private static let busy: TimeInterval = 10 * 60
    /// A new worktree has no commits of its own yet, and so looks merged.
    private static let worktreeRests: TimeInterval = 2 * 24 * 3600
    private static let atOnce = 4

    var roots: [String]
    var caches = CacheFolders.folder
    var apps: [CacheFolders.App] = []

    struct Result: Sendable {
        var items: [CleanupItem] = []
        var problems: [String] = []
    }

    func scan() async throws -> Result {
        var result = Result()
        do { result.items = try await Snapshots.all() } catch is CancellationError { throw CancellationError() } catch {
            result.problems.append(error.localizedDescription)
        }
        let running = try await InUse.now()
        // Without links, as the lists of open files have them.
        let found = try BuildFolders.find(in: roots.compactMap(Self.realPath))
        var candidates = found.builds.map { CleanupItem(kind: .build, path: $0) } + CacheFolders.find(in: caches)
        for repository in found.repositories {
            guard let trees = try await worktrees(of: repository) else {
                result.problems.append("The worktrees of \((repository as NSString).abbreviatingWithTildeInPath) could not be listed")
                continue
            }
            candidates += trees
        }
        let now = Date()
        // A few at a time: the disk is shared with whatever the user does.
        let checked = try await withThrowingTaskGroup(of: CleanupItem?.self) { group in
            var waiting = candidates.makeIterator()
            var items: [CleanupItem] = []
            for _ in 0..<Self.atOnce {
                if let next = waiting.next() { group.addTask { try await check(next, running, now) } }
            }
            while let item = try await group.next() {
                if let item, (item.bytes ?? 0) >= Self.smallest { items.append(item) }
                if let next = waiting.next() { group.addTask { try await check(next, running, now) } }
            }
            return items
        }
        result.items += checked.sorted { ($0.bytes ?? 0) > ($1.bytes ?? 0) }
        return result
    }

    static func realPath(_ path: String) -> String? {
        guard let real = realpath(path, nil) else { return nil }
        defer { free(real) }
        return String(cString: real)
    }

    private func worktrees(of repository: String) async throws -> [CleanupItem]? {
        guard let list = try await Git.output(repository, ["worktree", "list", "--porcelain"]) else { return nil }
        return Git.worktrees(in: list).filter { !$0.isLocked && !$0.isPrunable }.map {
            CleanupItem(
                kind: .worktree, path: $0.path, repository: repository,
                note: $0.branch.isEmpty ? "no branch" : "branch \($0.branch)"
            )
        }
    }

    /// The item with its size and state, or nil when it is not something to delete.
    func check(_ candidate: CleanupItem, _ running: InUse, _ now: Date) async throws -> CleanupItem? {
        var item = candidate
        item.blocked = nil
        switch item.kind {
        case .snapshot: return try await Snapshots.all().first { $0.path == item.path }
        case .build: guard try await Git.isIgnoredFolder(item.path) else { return nil }
        case .worktree:
            guard let trunk = try await Git.trunk(of: item.repository),
                  try await Git.isFinished(item.path, trunk: trunk) else { return nil }
        case .cache: break
        }
        let targets = item.targets.filter { FileManager.default.fileExists(atPath: $0) }
        guard !targets.isEmpty else { return nil }
        let size = try FolderSize.measure(targets)
        item.bytes = size.bytes
        item.changed = size.changed
        let age = size.changed.map { now.timeIntervalSince($0) } ?? .infinity
        switch item.kind {
        case .build:
            guard size.repositories.isEmpty else { return nil }
            item.note = BuildFolders.isRecognised(item.path) ? "" : "look inside first: it may hold more than build output"
            if age < Self.busy { item.blocked = "changed a moment ago" }
        case .worktree:
            // Another repository or worktree in it would go along, whatever it holds.
            let own = try await [item.path] + Git.submodules(item.path)
            guard age >= Self.worktreeRests, Set(size.repositories).isSubset(of: own) else { return nil }
            item.note = try await note(for: candidate)
        case .cache:
            if age < Self.busy { item.blocked = "changed a moment ago" }
            if let app = CacheFolders.owner(of: item.path, among: apps) { item.blocked = "quit \(app.name) first" }
        case .snapshot: break
        }
        item.blocked = item.blocked ?? running.reason(for: item.path)
        return item
    }

    private func note(for worktree: CleanupItem) async throws -> String {
        let branch = worktree.note.components(separatedBy: ", merged").first ?? worktree.note
        let ignored = try await Git.ignoredFiles(worktree.path)
        guard !ignored.isEmpty else { return "\(branch), merged" }
        let named = ignored.prefix(3).joined(separator: ", ") + (ignored.count > 3 ? " and \(ignored.count - 3) more" : "")
        return "\(branch), merged; not in git and deleted too: \(named)"
    }

    /// Deletes for good. Returns what went wrong; the rest is gone.
    func delete(_ picked: [CleanupItem]) async -> [String] {
        // Worktrees first: their build folders go with them.
        let ordered = picked.sorted { ($0.kind == .worktree ? 0 : 1) < ($1.kind == .worktree ? 0 : 1) }
        var problems: [String] = []
        for item in ordered {
            do { try await delete(item) } catch {
                problems.append("\((item.path as NSString).abbreviatingWithTildeInPath): \(error.localizedDescription)")
            }
        }
        return problems
    }

    private func delete(_ picked: CleanupItem) async throws {
        if picked.kind != .snapshot, !FileManager.default.fileExists(atPath: picked.path) { return }
        // The list may be old by now.
        guard let item = try await check(picked, InUse.now(), Date()), item.note == picked.note else { throw CleanupError.changed }
        if let reason = item.blocked { throw CleanupError.blocked(reason) }
        switch item.kind {
        case .snapshot: try await Snapshots.delete(item.path)
        case .worktree: try await remove(worktree: item)
        case .build, .cache:
            for target in item.targets where FileManager.default.fileExists(atPath: target) {
                try FileManager.default.removeItem(atPath: target)
            }
        }
    }

    private func remove(worktree item: CleanupItem) async throws {
        // Measuring it took a while.
        guard let trunk = try await Git.trunk(of: item.repository),
              try await Git.isFinished(item.path, trunk: trunk) else { throw CleanupError.changed }
        // Git refuses worktrees with submodules without --force; `check` has looked into those itself.
        let hasSubmodules = FileManager.default.fileExists(atPath: item.path + "/.gitmodules")
        let arguments = ["worktree", "remove"] + (hasSubmodules ? ["--force"] : []) + [item.path]
        let result = try await Git.run(item.repository, arguments, timeout: 900)
        guard result.status == 0 else { throw CleanupError.failed("git did not remove the worktree") }
    }
}
