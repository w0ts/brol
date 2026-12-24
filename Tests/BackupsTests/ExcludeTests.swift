import BrolKit
import Foundation
import Testing
@testable import Backups

private func gap(_ relative: String, isFolder: Bool = true, rclone: Bool = true, folders: [ExcludeGap.Folder] = []) -> ExcludeGap {
    ExcludeGap(path: "/Users/me/" + relative, relative: relative, isFolder: isFolder, bytes: 1, reason: "cache",
               inRclone: rclone, inTimeMachine: false, folders: folders)
}

private func replica(_ path: String) -> AuditSettings.Replica { .init(ssh: "attic", path: path) }

private func scratch() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("brol-\(UUID().uuidString)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}

struct ExcludeRulesTests {
    @Test func rulesAreAnchoredAndEscaped() throws {
        #expect(try ExcludeRules.rclone(gap("a b/Code Cache")) == "/a b/Code Cache/**")
        #expect(try ExcludeRules.rclone(gap("disk[1].iso", isFolder: false)) == #"/disk\[1\].iso"#)
        let folder = ExcludeGap.Folder(label: "home", root: "/Users/me", relative: "x*{y}")
        #expect(try ExcludeRules.syncthing(folder) == #"/x\*\{y\}"#)
    }

    @Test(arguments: ["", ".", "..", "a/../b", "/a", "a/", "a//b", "a\nb", " a", "a\u{0}b"])
    func unsafePathsAreRefusedEverywhere(_ path: String) {
        #expect(throws: ExcludeError.self) { try ExcludeRules.rclone(gap(path)) }
        #expect(throws: ExcludeError.self) { try ExcludeRules.remoteDelete(path, in: replica("/share/data/sync")) }
    }

    @Test(arguments: ["", "/", "/share", "/share/data", "share/data/sync", "/share/data/.."])
    func aReplicaNearTheTopOfTheDiskIsRefused(_ path: String) {
        #expect(throws: ExcludeError.self) { try ExcludeRules.remoteDelete("cache", in: replica(path)) }
    }

    /// The scripts run for real, the way ssh gets them, in a scratch home with names that a shell would trip over.
    private func run(_ script: String, home: URL) async throws -> Int32 {
        let whole = "HOME='\(home.path)'\n" + script
        return try await CommandRunner.run("/bin/sh", ["-c", ExcludeRules.transportable(whole)], timeout: 10).status
    }

    private func write(_ type: String, for root: URL, home: URL) throws {
        let config = home.appendingPathComponent(".config/syncthing")
        try FileManager.default.createDirectory(at: config, withIntermediateDirectories: true)
        try Data("<folder id=\"a\" path=\"\(root.path)\" type=\"\(type)\">\n".utf8)
            .write(to: config.appendingPathComponent("config.xml"))
    }

    @Test func remoteScriptsTouchOnlyTheirPath() async throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let root = home.appendingPathComponent("it's $HOME")
        let files = FileManager.default
        let name = "Cache\u{301} `ls`; $(ls)"
        for folder in [name, "Cache"] {
            try files.createDirectory(at: root.appendingPathComponent(folder), withIntermediateDirectories: true)
        }
        let ignore = root.appendingPathComponent(".stignore")
        try Data("/old".utf8).write(to: ignore)
        let target = replica(root.path)
        for _ in 0..<2 { #expect(try await run(ExcludeRules.remoteIgnore("/a b; ls", in: target), home: home) == 0) }
        #expect(try String(contentsOf: ignore, encoding: .utf8) == "/old\n/a b; ls\n")

        let delete = try ExcludeRules.remoteDelete(name, in: target)
        #expect(try await run(delete, home: home) == ExcludeRules.Refusal.notReceiveOnly.rawValue)
        try write("sendreceive", for: root, home: home)
        #expect(try await run(delete, home: home) == ExcludeRules.Refusal.notReceiveOnly.rawValue)
        #expect(try files.contentsOfDirectory(atPath: root.path).count == 3)
        try write("receiveonly", for: root, home: home)
        #expect(try await run(delete, home: home) == 0)
        #expect(try files.contentsOfDirectory(atPath: root.path).sorted() == [".stignore", "Cache"])
        #expect(try await run(delete, home: home) == ExcludeRules.Refusal.notFound.rawValue)
    }

    @Test func accentsAreComposedForSyncthingOnly() throws {
        let folder = ExcludeGap.Folder(label: "home", root: "/Users/me", relative: "Cache\u{301}")
        #expect(try Array(ExcludeRules.syncthing(folder).utf8) == Array("/Cach\u{e9}".utf8))
        #expect(try Array(ExcludeRules.rclone(gap("Cache\u{301}")).utf8) == Array("/Cache\u{301}/**".utf8))
        #expect(ExcludeRules.transportable("\u{e9}").utf8.allSatisfy { $0 < 128 })
    }

    @Test func exceptionsAreRecognised() {
        #expect(["!/a", "(?d)!/a", "(?i)(?d)!a"].allSatisfy(Syncthing.isException))
        #expect(!["/a!", "(?d)/a", "*.tmp"].contains(where: Syncthing.isException))
    }

    @Test func aFullDiskIsExplained() async {
        let error = "insufficient space on disk for database (/Users/me/index-v2): current 6.77 % < required 10 %\n"
        #expect(Syncthing.explained(error) == "disk too full, 6.77 % free and it needs 10 %")
        #expect(Syncthing.explained("folder path missing") == "folder path missing")
        #expect(await Syncthing.finding(config: "/nowhere/config.xml").level == .problem)
    }

    @Test func linksAndWindowsLineEndsWork() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let real = folder.appendingPathComponent("real"), link = folder.appendingPathComponent("link")
        try Data("/a\r\n/b\r\n".utf8).write(to: real)
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: real)
        let file = RuleFile(path: link.path)
        #expect(file.contains("/a") && file.contains("/b"))
        try file.add("/c", creating: false)
        let copy = try #require(FileManager.default.contentsOfDirectory(atPath: folder.path).first { $0.contains(".bak-") })
        #expect(try Data(contentsOf: folder.appendingPathComponent(copy)) == Data("/a\r\n/b\r\n".utf8))
        #expect(try FileManager.default.destinationOfSymbolicLink(atPath: link.path) == real.path)
    }

    @Test func ruleFilesKeepWhatTheyHadAndACopy() throws {
        let folder = try scratch()
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = RuleFile(path: folder.appendingPathComponent("excludes.txt").path)
        #expect(throws: ExcludeError.self) { try file.add("/a", creating: false) }
        try Data("# mine\n/b".utf8).write(to: URL(fileURLWithPath: file.path))
        try file.add("/a", creating: false)
        try file.add("/a", creating: false)
        #expect(try String(contentsOfFile: file.path, encoding: .utf8) == "# mine\n/b\n/a\n")
        let copies = try FileManager.default.contentsOfDirectory(atPath: folder.path).filter { $0.contains(".bak-") }
        #expect(copies.count == 1)
        #expect(try String(contentsOfFile: folder.path + "/" + copies[0], encoding: .utf8) == "# mine\n/b")
    }
}

struct ExcludeFixerTests {
    /// The audit's files, for a home folder with one gap in rclone and Syncthing and one large tree.
    private func fixer(in home: URL) throws -> ExcludeFixer {
        let path = home.path
        let settings = """
        {"rclone_exclude_file": "\(path)/excludes.txt", "allowlist": "\(path)/allow", "output_dir": "\(path)",
         "syncthing_config": "\(path)/none.xml",
         "syncthing_remotes": {"one": {"ssh": "a", "path": "/x/y/z"}, "two": [{"ssh": "b", "device": "shed", "path": "/x/y/z"}]}}
        """
        let latest = """
        {"findings": [{"abs_path": "\(path)/Cache", "rel_path": "Cache", "is_dir": true, "files": 1, "bytes": 5, "reason": "cache",
          "verdicts": {"rclone": false, "tm": null, "syncthing_paths": {"home": "\(path)"},
                       "gaps": {"rclone": true, "syncthing": {"home": "Cache"}}}}],
         "large_trees": [{"abs_path": "\(path)/Photos"}]}
        """
        try Data(settings.utf8).write(to: home.appendingPathComponent("settings.json"))
        try Data(latest.utf8).write(to: home.appendingPathComponent("latest.json"))
        try Data("# rules\n".utf8).write(to: home.appendingPathComponent("excludes.txt"))
        return try ExcludeFixer(settingsFile: home.appendingPathComponent("settings.json").path)
    }

    @Test func gapsCloseAsTheirFilesChange() async throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let fixer = try fixer(in: home)
        #expect(fixer.settings.replicas.mapValues { $0.map(\.name) } == ["one": ["a"], "two": ["shed"]])
        let open = try await fixer.openGaps()
        #expect(ExcludeGap.summary(open) == "1 path (rclone, Syncthing)")
        // No Syncthing to talk to here: that part stays open, and the other tool is done all the same.
        let problems = await fixer.exclude(try #require(open.first)) { _ in Issue.record("nothing was left behind") }
        #expect(problems.count == 1)
        #expect(try String(contentsOf: home.appendingPathComponent("excludes.txt"), encoding: .utf8) == "# rules\n/Cache/**\n")
        #expect(!FileManager.default.fileExists(atPath: home.path + "/.stignore"))
        #expect(ExcludeGap.summary(try await fixer.openGaps()) == "1 path (Syncthing)")
        try Data("/Cache\n".utf8).write(to: home.appendingPathComponent(".stignore"))
        #expect(try await fixer.openGaps().isEmpty)
    }

    @Test func foldersAreFoundByTheirPlaceNotTheirLabel() throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let xml = """
        <configuration><folder id="one" label="Docs" path="/a"/><folder id="two" label="Docs" path="/b/"/>
        <folder id="x" path="/c"/><folder id="y" path="/c"/>
        <gui><address>127.0.0.1:1</address><apikey>k</apikey></gui></configuration>
        """
        let file = home.appendingPathComponent("config.xml")
        try Data(xml.utf8).write(to: file)
        let syncthing = try Syncthing(config: file.path)
        func folder(_ root: String) -> ExcludeGap.Folder { .init(label: "Docs", root: root, relative: "x") }
        #expect(try syncthing.id(of: folder("/b")) == "two")
        #expect(throws: ExcludeError.self) { try syncthing.id(of: folder("/c")) }
        #expect(throws: ExcludeError.self) { try syncthing.id(of: folder("/d")) }
    }

    @Test func aKeptPathIsNotListedAndNothingElseChanges() async throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let fixer = try fixer(in: home)
        try fixer.keep(try #require(try await fixer.openGaps().first))
        #expect(try await fixer.openGaps().isEmpty)
        #expect(try String(contentsOf: home.appendingPathComponent("excludes.txt"), encoding: .utf8) == "# rules\n")
    }

    @Test func nothingIsDeletedWhileTheRuleIsMissing() async throws {
        let home = try scratch()
        defer { try? FileManager.default.removeItem(at: home) }
        let fixer = try fixer(in: home)
        let xml = "<configuration><gui><address>127.0.0.1:1</address><apikey>k</apikey></gui></configuration>"
        try Data(xml.utf8).write(to: home.appendingPathComponent("none.xml"))
        let folder = ExcludeGap.Folder(label: "home", root: home.path, relative: "Cache")
        let copies = OldCopies(folder: folder, bytes: 1, replicas: [])
        await #expect(throws: ExcludeError.notIgnored) { try await fixer.delete(copies) }
    }
}
