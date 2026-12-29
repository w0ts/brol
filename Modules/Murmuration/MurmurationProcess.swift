import Foundation

/// The program beside Brol. Its input stays open as long as Brol lives, and it ends with it.
@MainActor
final class MurmurationProcess {
    private let process = Process()
    private let input = Pipe()

    /// `ended` comes once, after the last line.
    init(
        _ program: URL, _ arguments: [String], line: @escaping @MainActor (String) -> Void,
        ended: @escaping @MainActor () -> Void
    ) throws {
        // A line for a program that is just gone is an error in `write`, not the end of Brol.
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw POSIXError(.init(rawValue: errno) ?? .EIO)
        }
        let output = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = Self.environment(ProcessInfo.processInfo.environment)
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try process.run()
        Task {
            do {
                for try await text in output.fileHandleForReading.bytes.lines { line(text) }
            } catch {
                NSLog("Brol Murmuration: reading from the program: \(error.localizedDescription)")
            }
            ended()
        }
    }

    func write(_ line: String) {
        do {
            try input.fileHandleForWriting.write(contentsOf: Data("\(line)\n".utf8))
        } catch {
            NSLog("Brol Murmuration: the program is gone: \(error.localizedDescription)")
        }
    }

    /// It ends at once. Only one can run, so the next has to find it gone.
    func stopAndWait() {
        if process.isRunning { process.terminate() }
        process.waitUntilExit()
    }

    var isRunning: Bool { process.isRunning }

    /// An app does not get the shell's folders, where `adb` usually is.
    nonisolated static func environment(_ now: [String: String]) -> [String: String] {
        now.merging(["PATH": "\(now["PATH"] ?? "/usr/bin:/bin"):/opt/homebrew/bin:/usr/local/bin"]) { _, new in new }
    }
}
