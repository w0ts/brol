import Foundation
import Testing
@testable import BrolKit

/// The hand-over script really runs here, on plain folders and without opening anything.
@Suite final class SelfUpdateTests {
    private let root = FileManager.default.temporaryDirectory.appendingPathComponent("brol it's \(UUID().uuidString)")
    private var target: URL { root.appendingPathComponent("Applications/Brol.app") }
    private var staged: URL { root.appendingPathComponent("work/unzipped/Brol.app") }
    private var work: URL { root.appendingPathComponent("work") }

    init() throws {
        try makeApp(at: target, version: "old")
        try makeApp(at: staged, version: "new")
    }

    deinit {
        do { try FileManager.default.removeItem(at: root) } catch { Issue.record(error) }
    }

    private func makeApp(at url: URL, version: String) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try version.write(to: url.appendingPathComponent("version"), atomically: true, encoding: .utf8)
    }

    private func installed() throws -> String {
        try String(contentsOf: target.appendingPathComponent("version"), encoding: .utf8)
    }

    private func siblings() throws -> [String] {
        try FileManager.default.contentsOfDirectory(atPath: target.deletingLastPathComponent().path)
    }

    private func launch(_ tool: String, _ arguments: [String]) throws -> Process {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        try process.run()
        return process
    }

    private func startHandOver(after pid: Int32) throws -> Process {
        let script = SelfUpdate.handOverScript(
            pid: pid, staged: staged, target: target, work: work, opener: "/usr/bin/true", registrar: "/usr/bin/true"
        )
        return try launch("/bin/sh", ["-c", script])
    }

    @Test func swapsTheAppOnlyAfterTheOldOneHasQuit() throws {
        let app = try launch("/bin/sleep", ["30"])
        let handOver = try startHandOver(after: app.processIdentifier)
        Thread.sleep(forTimeInterval: 1)
        #expect(try installed() == "old")

        app.terminate()
        app.waitUntilExit()
        handOver.waitUntilExit()
        #expect(try installed() == "new")
        #expect(try siblings() == ["Brol.app"])
        #expect(!FileManager.default.fileExists(atPath: work.path))
    }

    /// macOS drops the user's widgets when it meets an app without its extension.
    @Test func aHalfCopiedAppIsNeverInPlace() throws {
        for index in 0..<400 {
            try Data(count: 50_000).write(to: staged.appendingPathComponent("file\(index)"))
        }
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        let handOver = try startHandOver(after: quit.processIdentifier)
        while handOver.isRunning {
            // Gone for the moment between the two renames.
            guard let files = try? FileManager.default.contentsOfDirectory(atPath: target.path) else { continue }
            #expect(files.count == 1 || files.count == 401)
        }
        #expect(try installed() == "new")
    }

    @Test func endsTheOldVersionsExtensions() throws {
        let tool = target.appendingPathComponent("Contents/PlugIns/Widgets.appex/Widgets")
        try FileManager.default.createDirectory(at: tool.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: URL(fileURLWithPath: "/bin/sleep"), to: tool)
        let widgets = try launch(tool.path, ["30"])
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        Thread.sleep(forTimeInterval: 0.5)
        #expect(!widgets.isRunning)
        if widgets.isRunning { widgets.terminate() }
    }

    @Test func keepsTheOldAppWhenTheCopyFails() throws {
        try FileManager.default.removeItem(at: staged)
        let quit = try launch("/usr/bin/true", [])
        quit.waitUntilExit()
        try startHandOver(after: quit.processIdentifier).waitUntilExit()
        #expect(try installed() == "old")
        #expect(try siblings() == ["Brol.app"])
    }

    @Test func anAppSignedByAnotherTeamIsRefused() {
        let apple = URL(fileURLWithPath: "/System/Applications/Calculator.app")
        for (app, team) in [(apple, "ABCDE12345"), (staged, "ABCDE12345"), (apple, nil)] {
            #expect(throws: SelfUpdate.Failure.self) {
                try SelfUpdate.verifySignature(of: app, team: team, identifier: "com.apple.calculator")
            }
        }
    }

    @Test func onlyANewerVersionIsInstalled() throws {
        let contents = staged.appendingPathComponent("Contents")
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        let info = try PropertyListSerialization.data(
            fromPropertyList: ["CFBundleShortVersionString": "0.2.0"], format: .xml, options: 0
        )
        try info.write(to: contents.appendingPathComponent("Info.plist"))

        try SelfUpdate.verifyVersion(of: staged, newerThan: "0.1.1")
        #expect(throws: SelfUpdate.Failure.self) { try SelfUpdate.verifyVersion(of: staged, newerThan: "0.2.0") }
        #expect(throws: SelfUpdate.Failure.self) { try SelfUpdate.verifyVersion(of: target, newerThan: "0.1.1") }
    }
}
