import Foundation

/// Restarts the macOS services behind the clipboard shared with an iPhone, for when it stops pasting.
/// macOS starts them again by itself.
nonisolated enum HandoffRestart {
    static let services = ["useractivityd", "sharingd", "pboard"]

    /// Throws only when the command cannot be launched: `killall` also exits non-zero when a service
    /// was not running, which needs no fixing.
    static func run(launch: (String, [String]) throws -> Void = launchProcess) throws {
        try launch("/usr/bin/killall", services)
    }

    private static func launchProcess(path: String, arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(filePath: path)
        process.arguments = arguments
        try process.run()
    }
}
