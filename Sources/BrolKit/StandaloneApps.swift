import AppKit

/// A separately installed app that does the same job as a module, so both must not run.
public struct StandaloneApp: Sendable, Equatable {
    public let bundleID: String
    public let name: String

    public init(bundleID: String, name: String) {
        self.bundleID = bundleID
        self.name = name
    }
}

/// The running apps, behind a protocol so quitting can be tested without quitting anything.
@MainActor
public protocol AppProcesses {
    func isRunning(_ bundleID: String) -> Bool
    /// Asks the app to quit, as its own Quit menu item would. Never forces it.
    func requestQuit(_ bundleID: String)
}

@MainActor
public struct StandaloneQuitter {
    private let processes: any AppProcesses
    private let attempts: Int
    private let pause: Duration

    public init(processes: any AppProcesses, attempts: Int = 50, pause: Duration = .milliseconds(100)) {
        self.processes = processes
        self.attempts = attempts
        self.pause = pause
    }

    public func running(among apps: [StandaloneApp]) -> [StandaloneApp] {
        apps.filter { processes.isRunning($0.bundleID) }
    }

    /// Returns the apps that are still running after waiting for them to quit.
    public func quit(_ apps: [StandaloneApp]) async -> [StandaloneApp] {
        for app in apps { processes.requestQuit(app.bundleID) }
        for _ in 0..<attempts {
            if running(among: apps).isEmpty { return [] }
            try? await Task.sleep(for: pause)
        }
        return running(among: apps)
    }
}

public struct WorkspaceProcesses: AppProcesses {
    public init() {}

    public func isRunning(_ bundleID: String) -> Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).isEmpty
    }

    public func requestQuit(_ bundleID: String) {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).forEach { $0.terminate() }
    }
}
