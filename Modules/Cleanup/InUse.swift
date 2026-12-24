import BrolKit
import Foundation

/// What runs right now, to leave alone the folders it runs from or works in.
struct InUse: Sendable {
    /// Every open file and program, and the folders processes stand in.
    let openPaths: [String]
    let commands: [String]
    /// The launch agents of this user, by name.
    let agents: [String: [String]]

    static func now() async throws -> InUse {
        async let open = CommandRunner.run("/usr/sbin/lsof", ["-w", "-n", "-P", "-Fn"], timeout: 60)
        async let commands = CommandRunner.run("/bin/ps", ["-axww", "-o", "command="], timeout: 30)
        let (files, programs) = try await (open, commands)
        let paths = files.output.split(separator: "\n").filter { $0.hasPrefix("n/") }.map { String($0.dropFirst()) }
        let lines = programs.output.split(separator: "\n").map(String.init)
        // Never half an answer: then something in use could be deleted.
        guard !files.timedOut, !programs.timedOut, !paths.isEmpty, !lines.isEmpty else { throw CleanupError.cannotSeeWhatRuns }
        return InUse(openPaths: Array(Set(paths)), commands: lines, agents: agents())
    }

    func reason(for path: String) -> String? {
        let inside = path + "/"
        if openPaths.contains(where: { $0 == path || $0.hasPrefix(inside) }) { return "in use now" }
        if commands.contains(where: { $0.contains(inside) || $0.hasSuffix(path) }) { return "in use now" }
        let agent = agents.first { $0.value.contains { $0 == path || $0.contains(inside) } }
        return agent.map { "used by the background job \($0.key)" }
    }

    private static func agents() -> [String: [String]] {
        let folder = NSHomeDirectory() + "/Library/LaunchAgents"
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
        return names.filter { $0.hasSuffix(".plist") }.reduce(into: [:]) { found, name in
            guard let data = FileManager.default.contents(atPath: "\(folder)/\(name)"),
                  let job = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any]
            else { return }
            let single = [job["Program"], job["WorkingDirectory"]].compactMap { $0 as? String }
            found[String(name.dropLast(".plist".count))] = single + (job["ProgramArguments"] as? [String] ?? [])
        }
    }
}

enum CleanupError: LocalizedError {
    case cannotSeeWhatRuns
    case blocked(String)
    case changed
    case failed(String)

    var errorDescription: String? {
        switch self {
        case .cannotSeeWhatRuns: "cannot see which programs run, so nothing is deleted"
        case .blocked(let reason): reason
        case .changed: "it changed since the list was made"
        case .failed(let why): why
        }
    }
}
