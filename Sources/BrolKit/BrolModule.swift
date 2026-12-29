import AppKit

/// What a module tells the shell it needs from macOS, so permissions are asked in one place.
public enum ModulePermission: Sendable {
    case accessibility
    case inputMonitoring
    case microphone
    case speechRecognition
    case notifications
    case screenRecording
}

/// One tool inside Brol. The shell owns the only menu bar icon; a module never creates its own.
@MainActor
public protocol BrolModule: AnyObject {
    /// Stable key for the stored on/off choice.
    var id: String { get }
    var title: String { get }
    var permissions: [ModulePermission] { get }
    /// Apps the shell offers to quit before this module starts.
    var standaloneApps: [StandaloneApp] { get }
    /// True when the module itself steps aside while a standalone app runs; the shell then leaves it alone.
    var pausesForStandaloneApps: Bool { get }
    /// Set by the shell; a module calls it when its icon or menu items changed.
    var onChange: () -> Void { get set }
    /// Replaces the shell's icon while this module has something to show (a muted mic).
    var statusImage: NSImage? { get }
    /// True while `statusImage` warns that the screen is visible elsewhere: it then goes before other modules' icons.
    var isStatusUrgent: Bool { get }
    /// Called when the module is switched on. Throwing leaves it off, with the message in the menu.
    func start() throws
    /// Must undo everything `start` did: hot keys, event taps, remaps.
    func stop()
    /// Quick actions; without one the module has no icon in the menu.
    func menuItems() -> [NSMenuItem]

    // MARK: Preferences

    /// SF Symbol for the module's row in Preferences.
    var symbol: String { get }
    /// One line under the pane's title.
    var summary: String { get }
    /// Whether the settings can be edited now; `running` is what the shell knows about the module.
    func canEditSettings(whileRunning running: Bool) -> Bool
    /// The module's settings, below the shell's on/off switch and permissions. Only asked while
    /// `canEditSettings` holds, and asked again after it stopped holding. nil: nothing to show.
    func makeSettingsViewController() -> NSViewController?
    /// Set up by the shell: calling `open` shows Preferences on this module's pane.
    func connectSettings(open: @escaping @MainActor () -> Void)
}

public extension BrolModule {
    var permissions: [ModulePermission] { [] }
    var standaloneApps: [StandaloneApp] { [] }
    var pausesForStandaloneApps: Bool { false }
    var statusImage: NSImage? { nil }
    var isStatusUrgent: Bool { false }
    func menuItems() -> [NSMenuItem] { [] }
    var symbol: String { "puzzlepiece.extension" }
    var summary: String { "" }
    func canEditSettings(whileRunning running: Bool) -> Bool { running }
    func makeSettingsViewController() -> NSViewController? { nil }
    func connectSettings(open: @escaping @MainActor () -> Void) {}
}
