import AppKit
import ApplicationServices
import BrolKit

/// Hold the right button, draw a shape, release: the gesture's action runs.
public final class GesturesModule: BrolModule {
    public let id = "Gestures"
    public let title = "Mouse Gestures"
    public let permissions: [ModulePermission] = [.accessibility]
    public var onChange: () -> Void = {}
    public let symbol = "scribble.variable"
    public let summary = "Hold the right button, draw a shape and release to run a shortcut, a media key or a window action."

    private let defaults = UserDefaults.standard
    private lazy var cached = GestureStorage.load(from: defaults)
    private lazy var recognizer = Self.recognizer(for: cached)
    private let trail = TrailOverlay()
    private var tap: RightButtonTap?
    private var observers: [any NSObjectProtocol] = []
    private var openSettings: @MainActor () -> Void = {}

    public init() {}

    public func start() throws {
        guard tap == nil else { return }
        seedFromBetterTouchTool()
        let tap = RightButtonTap(handlers: .init(
            isNative: { [weak self] point in self?.leavesAlone(point) ?? true },
            trail: { [weak self] effect in self?.show(effect) }
        ))
        guard tap.start() else { throw GesturesError.noTap }
        self.tap = tap
        watchForInterruptions()
    }

    /// The first time, the gestures the user already draws are there without asking. Once anything is
    /// saved, even an empty list, only the pane's import button reads BetterTouchTool again.
    private func seedFromBetterTouchTool() {
        guard defaults.data(forKey: GestureStorage.key) == nil,
              let store = BTTStore.newestStore(in: BTTStore.folder) else { return }
        do {
            let found = BTTImport.convert(try BTTStore.rows(copying: store))
            guard !found.gestures.isEmpty else { return }
            save(cached.with(gestures: BTTImport.merge(found.gestures, into: cached.gestures)))
        } catch {
            NSLog("Brol Gestures: BetterTouchTool's gestures were not imported: %@", error.localizedDescription)
        }
    }

    public func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
        tap?.stop()
        tap = nil
        trail.hide()
    }

    public func menuItems() -> [NSMenuItem] {
        let count = cached.gestures.filter { $0.isEnabled && $0.action != nil }.count
        let status = NSMenuItem(title: count == 1 ? "1 gesture" : "\(count) gestures", action: nil, keyEquivalent: "")
        status.isEnabled = false
        let edit = NSMenuItem(title: "Edit Gestures…", action: #selector(MenuAction.run), keyEquivalent: "")
        let action = MenuAction { [weak self] in self?.openSettings() }
        edit.target = action
        edit.representedObject = action
        return [status, edit]
    }

    public func canEditSettings(whileRunning running: Bool) -> Bool { true }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.hosting(GesturesSettingsView(module: self))
    }

    public func connectSettings(open: @escaping @MainActor () -> Void) {
        openSettings = open
    }

    private static func recognizer(for settings: GestureSettings) -> Recognizer {
        Recognizer(gestures: settings.gestures.filter { $0.action != nil })
    }

    // MARK: - For the settings pane

    var settings: GestureSettings { cached }

    func save(_ next: GestureSettings) {
        cached = next
        recognizer = Self.recognizer(for: next)
        GestureStorage.save(next, to: defaults)
        onChange()
    }

    // MARK: - The gesture

    /// Decided at the press, while it waits: nothing to draw, or an excluded app or window.
    private func leavesAlone(_ point: GesturePoint) -> Bool {
        if !cached.gestures.contains(where: { $0.isEnabled && $0.action != nil }) { return true }
        let exclusions = Exclusions(rules: cached.exclusions)
        guard !exclusions.isEmpty, let pid = WindowLookup.process(at: point) else { return false }
        return exclusions.excludes(appPath: WindowLookup.appPath(of: pid)) { WindowLookup.title(at: point, of: pid) }
    }

    private func show(_ effect: RightButtonMachine.Effect) {
        switch effect {
        case .none: break
        case .begin(let points): trail.begin(points)
        case .extend(let point): trail.extend(to: point)
        case .cancel: trail.hide()
        case .finish(let points):
            trail.hide()
            // No match: nothing happens, neither an action nor a context menu.
            guard let action = recognizer.match(points)?.gesture.action else { return }
            // After the tap's callback has returned.
            Task { ActionRunner.run(action) }
        }
    }

    private func watchForInterruptions() {
        let names: [NSNotification.Name] = [
            NSWorkspace.willSleepNotification, NSWorkspace.screensDidSleepNotification,
            NSWorkspace.sessionDidResignActiveNotification, NSWorkspace.didWakeNotification,
        ]
        observers = names.map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.tap?.interrupt() }
            }
        }
    }
}

enum GesturesError: LocalizedError {
    case noTap

    var errorDescription: String? {
        "Allow Brol under Privacy & Security ▸ Accessibility, then switch Mouse Gestures on again."
    }
}

/// A menu item needs an Objective-C target; the item keeps it alive as its represented object.
@MainActor
private final class MenuAction: NSObject {
    private let action: @MainActor () -> Void

    init(_ action: @escaping @MainActor () -> Void) {
        self.action = action
    }

    @objc func run() {
        action()
    }
}
