import BrolKit
import Foundation

/// One server's health, from what the configured command prints there.
enum ServerCheck {
    /// `ssh` keeps this exit status for its own failures.
    private static let sshFailed: Int32 = 255

    static func arguments(for server: BackupsConfig.Server, command: String) -> [String] {
        let options = ["BatchMode=yes", "ConnectTimeout=8", "ServerAliveInterval=5", "ServerAliveCountMax=3"]
        let jump = server.jump.isEmpty ? [] : ["-J", server.jump]
        // After "--" a host can never be read as an option.
        return ["-T"] + options.flatMap { ["-o", $0] } + jump + ["--", server.host, command]
    }

    static func id(_ server: BackupsConfig.Server) -> String { "server.\(server.name)" }

    static func finding(for server: BackupsConfig.Server, _ result: CommandResult) -> Finding {
        func made(_ level: Finding.Level, _ detail: String, _ kind: String = "") -> Finding {
            Finding(id: id(server), name: server.name, level: level, detail: detail, kind: kind)
        }
        if result.timedOut { return made(.problem, "no answer in time", "unreachable") }
        if result.status == sshFailed { return made(.problem, "unreachable", "unreachable") }
        let lines = plain(result.output).split(separator: "\n")
            .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
            .filter { !$0.isEmpty }
        // A check that says nothing did not run: that must not look healthy.
        guard !lines.isEmpty else { return made(.problem, "the check printed nothing", "empty") }
        let problems = lines.filter { !$0.hasPrefix("✓") }.map { $0.trimmingPrefix(/[✗⚠?]\u{FE0E}?\u{FE0F}?\s*/) }
        guard problems.isEmpty else {
            // Its subject, the first word of each line: the rest counts days.
            let subjects = Set(problems.compactMap { $0.split(separator: " ").first }).sorted()
            return made(.problem, problems.joined(separator: "; "), subjects.joined(separator: ","))
        }
        return made(.good, lines.map { String($0.dropFirst()).trimmingCharacters(in: .whitespaces) }.joined(separator: "; "))
    }

    static func isUnreachable(_ result: CommandResult) -> Bool {
        result.timedOut || result.status == sshFailed
    }

    /// Without the terminal's colour codes.
    private static func plain(_ text: String) -> String {
        text.replacing(/\u{1B}\[[0-9;]*m/, with: "")
    }
}
