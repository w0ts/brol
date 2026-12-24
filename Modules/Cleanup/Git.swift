import BrolKit
import Foundation

/// Git's answers about a folder. None of the calls takes a lock that another git would trip over.
enum Git {
    private static let timeout: TimeInterval = 60

    static func run(_ folder: String, _ arguments: [String], timeout: TimeInterval = timeout) async throws -> CommandResult {
        try await CommandRunner.run("/usr/bin/git", ["--no-optional-locks", "-C", folder] + arguments, timeout: timeout)
    }

    /// The output, or nil when git failed.
    static func output(_ folder: String, _ arguments: [String]) async throws -> String? {
        let result = try await run(folder, arguments)
        return result.status == 0 && !result.timedOut ? result.output.trimmingCharacters(in: .newlines) : nil
    }

    /// Ignored itself, not only as part of an ignored folder (such a folder may hold anything), and nothing in it is
    /// under version control.
    static func isIgnoredFolder(_ path: String) async throws -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        guard try await run(parent, ["check-ignore", "-q", "--", path]).status == 0,
              try await run(parent, ["check-ignore", "-q", "--", parent]).status == 1,
              let tracked = try await output(parent, ["ls-files", "--", path]) else { return false }
        return tracked.isEmpty
    }

    struct Worktree: Equatable {
        var path: String
        var branch = ""
        var isLocked = false
        var isPrunable = false
    }

    /// The linked ones: git lists the main checkout first.
    static func worktrees(in porcelain: String) -> [Worktree] {
        porcelain.components(separatedBy: "\n\n").compactMap { block -> Worktree? in
            let lines = block.split(separator: "\n").map(String.init)
            guard let first = lines.first, first.hasPrefix("worktree ") else { return nil }
            var tree = Worktree(path: String(first.dropFirst("worktree ".count)))
            for line in lines.dropFirst() {
                if line.hasPrefix("branch refs/heads/") { tree.branch = String(line.dropFirst("branch refs/heads/".count)) }
                if line.hasPrefix("locked") { tree.isLocked = true }
                if line.hasPrefix("prunable") { tree.isPrunable = true }
            }
            return tree
        }.dropFirst().map { $0 }
    }

    /// The branch work is merged into: the remote's when there is one, so that merged also means pushed.
    static func trunk(of repository: String) async throws -> String? {
        if let head = try await output(repository, ["symbolic-ref", "-q", "--short", "refs/remotes/origin/HEAD"]) { return head }
        let hasRemote = try await output(repository, ["remote"])?.isEmpty == false
        for name in hasRemote ? ["origin/main", "origin/master"] : ["main", "master"]
        where try await output(repository, ["rev-parse", "-q", "--verify", name]) != nil { return name }
        return nil
    }

    /// Also what a submodule's own settings would hide.
    private static let status = ["status", "--porcelain", "--untracked-files=all", "--ignore-submodules=none"]

    /// Merged, with nothing uncommitted, and nothing in its submodules that is only there.
    static func isFinished(_ worktree: String, trunk: String) async throws -> Bool {
        guard try await run(worktree, ["merge-base", "--is-ancestor", "HEAD", trunk]).status == 0,
              try await output(worktree, status)?.isEmpty == true,
              // Edits git was told not to mention.
              let files = try await output(worktree, ["ls-files", "-v"]),
              !files.split(separator: "\n").contains(where: { $0.first == "S" || $0.first?.isLowercase == true }),
              let only = try await output(worktree, [
                  "submodule", "foreach", "--quiet", "--recursive",
                  "git log --oneline --branches HEAD --not --remotes && git stash list"
                      + " && git status --porcelain --untracked-files=all --ignored --ignore-submodules=none"
                      + " && { git ls-files -v | grep '^[[:lower:]S]' || true; }",
              ]) else { return false }
        return only.isEmpty
    }

    static func submodules(_ worktree: String) async throws -> [String] {
        let list = try await output(worktree, ["submodule", "foreach", "--quiet", "--recursive", "pwd -P"])
        guard let list else { throw CleanupError.failed("git did not list the submodules") }
        return list.split(separator: "\n").map(String.init)
    }

    /// What git ignores in it, apart from what a build tool made: it would be deleted along.
    static func ignoredFiles(_ worktree: String) async throws -> [String] {
        guard let list = try await output(worktree, [
            // Whole folders, not each file in them.
            "-c", "core.quotePath=false", "status", "--porcelain", "--untracked-files=normal", "--ignored",
        ]) else {
            throw CleanupError.failed("git did not list the ignored files")
        }
        return list.split(separator: "\n").filter { $0.hasPrefix("!! ") }
            .map { $0.dropFirst(3).trimmingCharacters(in: CharacterSet(charactersIn: "\"/")) }
            .filter { !BuildFolders.isRecognised("\(worktree)/\($0)") && !$0.hasSuffix(".DS_Store") }
    }
}
