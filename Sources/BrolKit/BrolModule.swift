import AppKit

/// What a module tells the shell it needs from macOS, so permissions are asked in one place.
public enum ModulePermission: Sendable {
    case accessibility
    case inputMonitoring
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
    /// Called when the module is switched on. Throwing leaves it off, with the message in the menu.
    func start() throws
    /// Must undo everything `start` did: hot keys, event taps, remaps.
    func stop()
    func menuItems() -> [NSMenuItem]
}

public extension BrolModule {
    var permissions: [ModulePermission] { [] }
    var standaloneApps: [StandaloneApp] { [] }
    var pausesForStandaloneApps: Bool { false }
    var statusImage: NSImage? { nil }
}
