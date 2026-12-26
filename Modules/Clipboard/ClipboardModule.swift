import AppKit
import BrolKit
import Defaults

/// Maccy, compiled into Brol, on Maccy's own preferences and history.
public final class ClipboardModule: BrolModule {
    public let id = "Clipboard"
    public let title = "Clipboard"
    public let standaloneApps = [StandaloneApp(bundleID: "org.p0deje.Maccy", name: "Maccy")]
    public let permissions: [ModulePermission] = [.accessibility]
    public let pausesForStandaloneApps = true
    public var onChange: () -> Void = {}
    public let symbol = "doc.on.clipboard"
    public let summary = "Maccy: the clipboard history."
    private var openSettings: () -> Void = {}

    private enum StartFailure: LocalizedError {
        case maccyRunning

        var errorDescription: String? { "quit Maccy first, then switch this on again" }
    }

    private var engine: MaccyEngine?
    private var runningApps: NSKeyValueObservation?
    /// True while the standalone app is running: two watchers must not write one store.
    private var isPaused = false
    private var resumeFailure: String?
    private var handoffFailure: String?
    private var quitObserver: (any NSObjectProtocol)?

    public init() {
        // Registered before the shell's delegate, so the module still counts as running when this is called.
        quitObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.clearHistoryIfAskedTo() }
        }
    }

    public func start() throws {
        guard !isStandaloneRunning else { throw StartFailure.maccyRunning }
        try run()
        // Not the workspace's launch notification: it is not posted for menu bar apps like Maccy.
        runningApps = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.standaloneMayHaveChanged() }
        }
    }

    public func stop() {
        runningApps?.invalidate()
        runningApps = nil
        engine?.halt()
        isPaused = false
        resumeFailure = nil
    }

    public func menuItems() -> [NSMenuItem] {
        if isPaused {
            let title = resumeFailure.map { "⚠︎ Could not resume: \($0)" } ?? "Paused while Maccy is running"
            return [NSMenuItem(title: title, action: nil, keyEquivalent: "")] + handoffItems()
        }
        guard engine != nil else { return [] }
        let ignore = item("Ignore New Copies", #selector(toggleIgnoring))
        ignore.state = Defaults[.ignoreEvents] ? .on : .off
        return [
            item("Show Clipboard History", #selector(showHistory)),
            ignore,
        ] + handoffItems()
    }

    private func handoffItems() -> [NSMenuItem] {
        let fix = item("Fix iPhone Copy and Paste", #selector(restartHandoff))
        guard let handoffFailure else { return [fix] }
        return [fix, NSMenuItem(title: "⚠︎ Could not restart: \(handoffFailure)", action: nil, keyEquivalent: "")]
    }

    public func connectSettings(open: @escaping @MainActor () -> Void) {
        openSettings = open
    }

    /// Maccy's settings read its history and preferences, which are only set up once the engine runs.
    public func canEditSettings(whileRunning running: Bool) -> Bool {
        running && !isPaused
    }

    public func makeSettingsViewController() -> NSViewController? {
        engine.map { _ in SettingsControllers.tabs(MaccySettingsPanes.all()) }
    }

    private var isStandaloneRunning: Bool {
        MaccyLocation.isStandaloneRunning(in: NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
    }

    private func run() throws {
        let location = MaccyLocation.resolve(
            home: FileManager.default.homeDirectoryForCurrentUser,
            brolSupport: URL.applicationSupportDirectory.appending(path: "Brol")
        ) { FileManager.default.fileExists(atPath: $0.path) }
        MaccyData.configure(location)
        try DataPreflight.check(location, persistedKeys: DataPreflight.persistedKeys(of: location))
        // Nothing to do when the store is there; a new one needs its folder first.
        try FileManager.default.createDirectory(
            at: location.store.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        let engine = engine ?? MaccyEngine { [weak self] in self?.openSettings() }
        self.engine = engine
        engine.start()
    }

    private func standaloneMayHaveChanged() {
        guard runningApps != nil, isStandaloneRunning != isPaused else { return }
        if isStandaloneRunning {
            engine?.halt()
            isPaused = true
        } else {
            do {
                try run()
                isPaused = false
                resumeFailure = nil
            } catch {
                resumeFailure = error.localizedDescription
                NSLog("Brol clipboard: could not resume: %@", error.localizedDescription)
            }
        }
        onChange()
    }

    private func clearHistoryIfAskedTo() {
        guard runningApps != nil, !isPaused, Defaults[.clearOnQuit] else { return }
        History.shared.clear()
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func showHistory() {
        // After the menu has closed, or it would take the focus back.
        DispatchQueue.main.async { [weak self] in self?.engine?.togglePopup() }
    }

    @objc private func restartHandoff() {
        do {
            try HandoffRestart.run()
            handoffFailure = nil
        } catch {
            handoffFailure = error.localizedDescription
            NSLog("Brol clipboard: could not restart Handoff: %@", error.localizedDescription)
        }
        onChange()
    }

    @objc private func toggleIgnoring() {
        Defaults[.ignoreEvents].toggle()
    }
}
