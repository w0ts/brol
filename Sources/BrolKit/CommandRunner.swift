import Foundation
import os

public struct CommandResult: Equatable, Sendable {
    public var status: Int32
    public var output: String
    public var timedOut: Bool

    public init(status: Int32, output: String = "", timedOut: Bool = false) {
        self.status = status
        self.output = output
        self.timedOut = timedOut
    }
}

/// Runs a system tool off the main thread. It is ended after `timeout`, or when the task is cancelled.
public enum CommandRunner {
    /// Time to end by itself after SIGTERM.
    private static let grace: TimeInterval = 3

    public static func run(_ tool: String, _ arguments: [String], timeout: TimeInterval) async throws -> CommandResult {
        let child = Child()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(with: Result { try runAndWait(tool, arguments, timeout, child) })
                }
            }
        } onCancel: {
            child.end(grace: grace)
        }
    }

    private static func runAndWait(
        _ tool: String, _ arguments: [String], _ timeout: TimeInterval, _ child: Child
    ) throws -> CommandResult {
        // A file, not a pipe: a pipe stays open as long as any process the tool left behind.
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("brol-\(UUID().uuidString)")
        try Data().write(to: file, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: file) }
        let output = try FileHandle(forWritingTo: file)
        defer { try? output.close() }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        try child.start(process)
        let deadline = DispatchWorkItem { child.end(grace: grace) }
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + timeout, execute: deadline)
        process.waitUntilExit()
        deadline.cancel()
        child.finished()
        return CommandResult(
            status: process.terminationStatus, output: String(decoding: try Data(contentsOf: file), as: UTF8.self),
            timedOut: process.terminationReason == .uncaughtSignal
        )
    }
}

/// The running process, so that a cancelled task or the deadline can end it, but never a later one with its pid.
private final class Child: Sendable {
    private struct State {
        var pid: pid_t?
        var isCancelled = false
    }

    private let state = OSAllocatedUnfairLock(initialState: State())

    func start(_ process: Process) throws {
        if state.withLock({ $0.isCancelled }) { throw CancellationError() }
        try process.run()
        let pid = process.processIdentifier
        let isLate = state.withLock { state in
            state.pid = pid
            return state.isCancelled
        }
        if isLate { signal(SIGTERM) }
    }

    func finished() {
        state.withLock { $0.pid = nil }
    }

    func end(grace: TimeInterval) {
        state.withLock { $0.isCancelled = true }
        signal(SIGTERM)
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + grace) { self.signal(SIGKILL) }
    }

    private func signal(_ number: Int32) {
        state.withLock { state in
            if let pid = state.pid { kill(pid, number) }
        }
    }
}
