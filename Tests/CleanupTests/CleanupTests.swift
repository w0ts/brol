import BrolKit
import Foundation
import Testing
@testable import Cleanup

/// A folder of its own for each test, with real git repositories in it.
private final class Sandbox {
    let root: String

    init() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("cleanup-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // git answers with the real path, without /var's link.
        root = try #require(folder.path.withCString { realpath($0, nil) }.map { pointer in
            defer { free(pointer) }
            return String(cString: pointer)
        })
    }

    deinit { try? FileManager.default.removeItem(atPath: root) }

    func write(_ path: String, _ text: String = "x", age: TimeInterval = 0) throws {
        let url = URL(fileURLWithPath: "\(root)/\(path)")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
    }

    func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: "\(root)/\(path)") }

    @discardableResult
    func git(_ folder: String, _ arguments: String...) async throws -> String {
        let who = ["-c", "user.name=t", "-c", "user.email=t@example.com", "-c", "commit.gpgsign=false", "-c", "core.hooksPath=/dev/null", "-c", "protocol.file.allow=always"]
        let result = try await CommandRunner.run("/usr/bin/git", ["-C", "\(root)/\(folder)"] + who + arguments, timeout: 30)
        try #require(result.status == 0, "git \(arguments)")
        return result.output
    }

    func repository() async throws {
        try write("app/.gitignore", "target/\nbuild/\nscratch/\nLocal.cfg\n")
        try write("app/main.rs")
        try await git("app", "init", "-q", "-b", "main")
        try await git("app", "add", ".")
        try await git("app", "commit", "-q", "-m", "one")
    }
}

private let day: TimeInterval = 24 * 3600
private let idle = InUse(openPaths: [], commands: [], agents: [:])

struct CleanupTests {
    @Test func onlyIgnoredFoldersWithoutTrackedFilesAreOffered() async throws {
        let box = try Sandbox()
        try await box.repository()
        try box.write("app/target/CACHEDIR.TAG", age: day)
        try box.write("app/scratch/build/keep.txt", age: day)        // only ignored with the folder around it
        try box.write("app/lib/target/tracked.txt", age: day)
        try await box.git("app", "add", "-f", "lib/target/tracked.txt")
        try box.write("app/node_modules/x.js", age: day)             // not ignored here
        try box.write("loose/target/x", age: day)                    // no repository
        try box.write("app/build/clone/.git/HEAD", age: day)         // somebody's repository inside
        let found = try BuildFolders.find(in: [box.root])
        #expect(found.repositories == ["\(box.root)/app"])
        #expect(found.builds.count == 6)
        let cleaner = Cleaner(roots: [box.root])
        var offered: [String] = []
        for path in found.builds {
            if let item = try await cleaner.check(CleanupItem(kind: .build, path: path), idle, Date()) { offered.append(item.path) }
        }
        #expect(offered == ["\(box.root)/app/target"])
    }

    @Test func deletesTheFolderButNotWhatALinkPointsTo() async throws {
        let box = try Sandbox()
        try await box.repository()
        try box.write("precious/a.txt", age: day)
        try box.write("app/target/CACHEDIR.TAG", age: day)
        try FileManager.default.createSymbolicLink(atPath: "\(box.root)/app/target/link", withDestinationPath: "\(box.root)/precious")
        let problems = await Cleaner(roots: [box.root]).delete([CleanupItem(kind: .build, path: "\(box.root)/app/target")])
        #expect(problems.isEmpty)
        #expect(!box.exists("app/target"))
        #expect(box.exists("precious/a.txt") && box.exists("app/main.rs"))
    }

    @Test func aBuildThatRunsNowIsLeftAlone() async throws {
        let box = try Sandbox()
        try await box.repository()
        try box.write("app/target/CACHEDIR.TAG")
        let problems = await Cleaner(roots: [box.root]).delete([CleanupItem(kind: .build, path: "\(box.root)/app/target")])
        #expect(problems.count == 1 && box.exists("app/target/CACHEDIR.TAG"))
    }

    @Test func onlyFinishedWorktreesAreOffered() async throws {
        let box = try Sandbox()
        try await box.repository()
        for name in ["done", "dirty", "ahead", "new"] { try await box.git("app", "worktree", "add", "-q", "-b", name, "../\(name)") }
        for name in ["done", "dirty", "ahead"] {
            for file in ["main.rs", ".gitignore"] { try box.write("\(name)/\(file)", file == "main.rs" ? "x" : "target/\nbuild/\nscratch/\nLocal.cfg\n", age: 9 * day) }
            try box.write("\(name)/.git", try String(contentsOfFile: "\(box.root)/\(name)/.git", encoding: .utf8), age: 9 * day)
        }
        try box.write("done/Local.cfg", age: 9 * day)
        try box.write("dirty/new.rs", age: 9 * day)
        try await box.git("ahead", "commit", "-q", "--allow-empty", "-m", "two")
        let list = Git.worktrees(in: try await box.git("app", "worktree", "list", "--porcelain"))
        #expect(list.map(\.branch).sorted() == ["ahead", "dirty", "done", "new"])
        let cleaner = Cleaner(roots: [box.root])
        var offered: [CleanupItem] = []
        for tree in list {
            let candidate = CleanupItem(kind: .worktree, path: tree.path, repository: "\(box.root)/app", note: "branch \(tree.branch)")
            if let item = try await cleaner.check(candidate, idle, Date()) { offered.append(item) }
        }
        #expect(offered.map(\.note) == ["branch done, merged; not in git and deleted too: Local.cfg"])
        #expect(await cleaner.delete(offered).isEmpty)
        #expect(!box.exists("done") && box.exists("dirty") && box.exists("app/main.rs"))
        #expect(try await box.git("app", "branch", "--list", "done").contains("done"))
    }

    /// One merged worktree named "done", old enough to be offered.
    private func offer(_ box: Sandbox) async throws -> CleanupItem? {
        let candidate = CleanupItem(kind: .worktree, path: "\(box.root)/done", repository: "\(box.root)/app", note: "branch done")
        return try await Cleaner(roots: [box.root]).check(candidate, idle, Date().addingTimeInterval(9 * day))
    }

    @Test func hiddenWorkKeepsAWorktree() async throws {
        let box = try Sandbox()
        try await box.repository()
        try await box.git("app", "worktree", "add", "-q", "-b", "done", "../done")
        #expect(try await offer(box) != nil)
        try box.write("done/build/notes.txt")
        #expect(try await offer(box)?.note.hasSuffix("not in git and deleted too: build") == true)
        try await box.git("done", "update-index", "--skip-worktree", "main.rs")
        #expect(try await offer(box) == nil)
        try await box.git("done", "update-index", "--no-skip-worktree", "main.rs")
        #expect(try await offer(box) != nil)
        try await box.git("done", "worktree", "add", "-q", "-b", "inner", "build/inner")
        #expect(try await offer(box) == nil)
    }

    @Test func workInASubmoduleKeepsAWorktree() async throws {
        let box = try Sandbox()
        try box.write("part/.gitignore", ".env\n")
        try box.write("part/a.txt")
        try await box.git("part", "init", "-q", "-b", "main")
        try await box.git("part", "add", ".")
        try await box.git("part", "commit", "-q", "-m", "part")
        try await box.repository()
        try await box.git("app", "submodule", "add", "-q", "../part", "part")
        try await box.git("app", "config", "-f", ".gitmodules", "submodule.part.ignore", "all")
        try await box.git("app", "add", ".")
        try await box.git("app", "commit", "-q", "-m", "submodule")
        try await box.git("app", "worktree", "add", "-q", "-b", "done", "../done")
        try await box.git("done", "submodule", "update", "-q", "--init")
        #expect(try await offer(box) != nil)
        try box.write("done/part/.env")
        #expect(try await offer(box) == nil)
        try FileManager.default.removeItem(atPath: "\(box.root)/done/part/.env")
        try box.write("done/part/a.txt", "edited")
        #expect(try await offer(box) == nil)
    }

    @Test func findsRepositoriesWhateverTheFolderAroundIsCalled() throws {
        let box = try Sandbox()
        try box.write("repositories/app/build/clone/.git/HEAD")
        try box.write("repositories/app/build/checkouts/package/.git/HEAD")
        let build = "\(box.root)/repositories/app/build"
        #expect(try FolderSize.measure([build]).repositories == ["\(build)/clone"])
    }

    @Test func aWorktreeMustBePushedWhenThereIsARemote() async throws {
        let box = try Sandbox()
        try await box.repository()
        try await box.git(".", "clone", "-q", "--bare", "app", "remote.git")
        try await box.git("app", "remote", "add", "origin", "../remote.git")
        try await box.git("app", "fetch", "-q")
        #expect(try await Git.trunk(of: "\(box.root)/app") == "origin/main")
        try await box.git("app", "commit", "-q", "--allow-empty", "-m", "only here")
        #expect(try await !Git.isFinished("\(box.root)/app", trunk: "origin/main"))
    }

    @Test func whatRunsIsInUse() {
        let running = InUse(
            openPaths: ["/a/app/target/release/tool"], commands: ["/b/.venv/bin/python run.py"],
            agents: ["my.job": ["/c/build/job"]]
        )
        #expect(running.reason(for: "/a/app/target") != nil)
        #expect(running.reason(for: "/a/app/targ") == nil)
        #expect(running.reason(for: "/b/.venv") != nil)
        #expect(running.reason(for: "/c/build") == "used by the background job my.job")
        #expect(running.reason(for: "/d") == nil)
    }

    @Test func seesTheProcessesOfThisMac() async throws {
        let running = try await InUse.now()
        #expect(running.reason(for: FileManager.default.currentDirectoryPath) != nil)
    }

    @Test func cachesKeepLocalHistoryAndWaitForTheirApp() throws {
        let box = try Sandbox()
        for path in ["com.spotify.client/a", "com.apple.Safari/a", "JetBrains/Idea1/caches/a", "JetBrains/Idea1/LocalHistory/a", "JetBrains/Daemon/a"] {
            try box.write(path)
        }
        let found = CacheFolders.find(in: box.root).sorted { $0.path < $1.path }
        #expect(found.flatMap(\.targets) == ["\(box.root)/JetBrains/Idea1/caches", "\(box.root)/com.spotify.client"])
        let apps = [CacheFolders.App(bundleID: "com.jetbrains.intellij", name: "IntelliJ IDEA"), .init(bundleID: "com.google.Chrome", name: "Google Chrome")]
        #expect(CacheFolders.owner(of: CacheFolders.folder + "/JetBrains/Idea1", among: apps)?.name == "IntelliJ IDEA")
        #expect(CacheFolders.owner(of: CacheFolders.folder + "/Google", among: apps)?.name == "Google Chrome")
        #expect(CacheFolders.owner(of: CacheFolders.folder + "/com.spotify.client", among: apps) == nil)
    }

    @Test func readsSnapshots() {
        let list = "Snapshots for disk /:\ncom.apple.TimeMachine.2026-12-18-065843.local\ncom.apple.os.update-1234\n"
        #expect(Snapshots.dates(in: list) == ["2026-12-18-065843"])
        #expect(Snapshots.date("2026-12-18-065843") != nil)
    }

    @Test func tellsOnceADayUntilThereIsSpaceAgain() {
        let now = Date()
        func state(_ percent: Int64) -> DiskSpace.State { .init(free: percent, total: 100) }
        #expect(DiskSpace.alert(state(14), told: nil, now: now).tell)
        #expect(!DiskSpace.alert(state(14), told: now.addingTimeInterval(-3600), now: now).tell)
        #expect(DiskSpace.alert(state(14), told: now.addingTimeInterval(-25 * 3600), now: now).tell)
        #expect(DiskSpace.alert(state(16), told: now, now: now).told == now)
        #expect(DiskSpace.alert(state(20), told: now, now: now).told == nil)
    }

    @Test func doesNotCountAWorktreesBuildsTwice() {
        let items = [
            CleanupItem(kind: .worktree, path: "/w/a", bytes: 10), CleanupItem(kind: .build, path: "/w/a/target", bytes: 8),
            CleanupItem(kind: .build, path: "/w/ab/target", bytes: 5),
        ]
        #expect(items.freedBytes == 15)
        #expect([CleanupItem].init().advice == "Brol found nothing it could clean.")
    }
}
