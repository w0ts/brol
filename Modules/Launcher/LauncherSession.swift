import AppKit
import BrolKit
import CapsCanaveralCore

/// Everything the running launcher holds; made at module start, undone by `stop`.
@MainActor
final class LauncherSession {
    private(set) var memory: PickMemory
    private(set) var refusedKeys: [HotKey] = []
    private(set) var remapProblem: String?

    private let store = PickStore()
    private let memoryWritable: Bool
    private let launcher = LauncherController()
    private let remapper = CapsLockRemapper()
    private let hotKeys: HotKeyCenter
    private var deviceWatcher: DeviceWatcher?
    private var wakeObserver: (any NSObjectProtocol)?
    private var apps: [AppEntry]
    private let settingsPanes = SettingsIndex.scan()
    private var isScanning = false
    private var saveFailureShown = false
    /// Fast mode: whether the latest Caps Lock press is the one that opened the launcher.
    private var capsLockPressOpenedLauncher = false

    /// Kept for the process's life: its Carbon handler holds an unretained pointer to it.
    private static var sharedHotKeys: HotKeyCenter?
    private static var activeSession: LauncherSession?
    /// One watchdog shell is enough for the process.
    private static var watchdogStarted = false
    private var remapRetries: Task<Void, Never>?

    init() throws {
        hotKeys = try Self.hotKeyCenter()
        let loaded = PickLoader.load(store, now: Date())
        memoryWritable = loaded.isWritable
        apps = AppIndex.scan() + settingsPanes
        memory = loaded.memory.pruning(
            keeping: Set(loaded.memory.knownPaths.filter { FileManager.default.fileExists(atPath: $0) })
        )
        Self.activeSession = self
        launcher.apps = { [unowned self] in apps }
        launcher.memory = { [unowned self] in memory }
        launcher.onOpen = { [unowned self] app, typed in open(app, typed: typed) }
        EditMenu.ensureInstalled()
        registerHotKeys()
        applyRemap()
        reapplyRemapSoon()
        startWatchdog()
        watchKeyboardsAndWake()
        if let problem = loaded.problem {
            DispatchQueue.main.async { Self.showAlert("Learned picks could not be read", problem) }
        }
    }

    func stop(restoreCapsLock: Bool) {
        remapRetries?.cancel()
        launcher.hide()
        refusedKeys = hotKeys.set([])
        deviceWatcher?.stop()
        deviceWatcher = nil
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        Self.activeSession = nil
        guard restoreCapsLock else { return }
        do {
            try remapper.restore()
        } catch {
            Log.app.error("restoring Caps Lock failed: \(String(describing: error), privacy: .public)")
            Self.showAlert("Caps Lock could not be restored", String(describing: error))
        }
    }

    // MARK: - Launcher

    private func toggleLauncher() {
        if !launcher.isVisible { rescanInBackground() }
        launcher.toggle()
    }

    func forgetPicks() {
        let alert = NSAlert()
        alert.messageText = "Forget all learned picks?"
        alert.informativeText = "Apps are ranked by name only until the launcher learns again."
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        memory = memory.forgettingAll()
        saveMemory()
    }

    func forgetPick(typed: String) {
        memory = memory.removingPick(typed: typed)
        saveMemory()
    }

    var learnedPicks: [LearnedPick] {
        LearnedPick.list(memory, apps: apps)
    }

    func registerHotKeys() {
        refusedKeys = hotKeys.set(Preferences.trigger.hotKeys)
    }

    private func open(_ app: AppEntry, typed: String) {
        memory = memory.recording(query: typed, path: app.path, at: Date())
        saveMemory()
        if let address = app.openURL {
            guard let url = URL(string: address), NSWorkspace.shared.open(url) else {
                Self.showAlert("Could not open \(app.name)", "macOS refused the address \(address).")
                return
            }
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        let name = app.name
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: app.path), configuration: configuration) { _, error in
            guard let message = error?.localizedDescription else { return }
            Task { @MainActor in Self.showAlert("Could not open \(name)", message) }
        }
    }

    /// Picks up apps installed or removed since the last look; the list in use stays until the scan ends.
    private func rescanInBackground() {
        guard !isScanning else { return }
        isScanning = true
        Task.detached(priority: .userInitiated) {
            let scannedApps = AppIndex.scan()
            await MainActor.run { [weak self] in
                guard let self else { return }
                isScanning = false
                let scanned = scannedApps + settingsPanes
                guard scanned != apps else { return }
                apps = scanned
                launcher.refreshIfVisible()
            }
        }
    }

    private func saveMemory() {
        guard memoryWritable else { return }
        do {
            try store.save(memory)
        } catch {
            Log.app.error("saving learned picks failed: \(String(describing: error), privacy: .public)")
            guard !saveFailureShown else { return }
            saveFailureShown = true
            Self.showAlert("Learned picks could not be saved", error.localizedDescription)
        }
    }

    // MARK: - Keys

    private static func hotKeyCenter() throws -> HotKeyCenter {
        if let sharedHotKeys { return sharedHotKeys }
        let center = try HotKeyCenter(
            onPress: { key in activeSession?.hotKeyPressed(key) },
            onRelease: { key in activeSession?.hotKeyReleased(key) }
        )
        sharedHotKeys = center
        return center
    }

    private func hotKeyPressed(_ key: HotKey) {
        if key == .capsLock { capsLockPressOpenedLauncher = !launcher.isVisible }
        toggleLauncher()
    }

    /// Fast mode: Caps Lock held while typing, then let go, opens the selection.
    private func hotKeyReleased(_ key: HotKey) {
        guard key == .capsLock, Preferences.fastMode, capsLockPressOpenedLauncher, launcher.isVisible else { return }
        capsLockPressOpenedLauncher = false
        launcher.openSelectionIfTyped()
    }

    private func applyRemap() {
        remapper.apply { [weak self] problem in
            self?.remapProblem = problem
            if let problem { Log.app.error("Caps Lock remap failed: \(problem, privacy: .public)") }
        }
    }

    /// The watchdog of a just-quit Caps Canaveral or Brol polls every second and clears the mapping it finds.
    private func reapplyRemapSoon() {
        remapRetries = Task { [weak self] in
            for _ in 0..<2 {
                try? await Task.sleep(for: .seconds(2))
                guard !Task.isCancelled else { return }
                self?.applyRemap()
            }
        }
    }

    /// Gives Caps Lock back if Brol dies without quitting.
    private func startWatchdog() {
        guard !Self.watchdogStarted else { return }
        do {
            try remapper.startWatchdog(pid: ProcessInfo.processInfo.processIdentifier)
            Self.watchdogStarted = true
        } catch {
            Log.app.error("watchdog not started: \(String(describing: error), privacy: .public)")
        }
    }

    private func watchKeyboardsAndWake() {
        let watcher = DeviceWatcher { [weak self] in self?.applyRemap() }
        watcher.start()
        deviceWatcher = watcher
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.applyRemap() }
        }
    }

    private static func showAlert(_ title: String, _ message: String) {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        NSApp.activate()
        alert.runModal()
    }
}
