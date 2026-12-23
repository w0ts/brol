import AppKit
import Synchronization

/// What Brol drives: Rectangle without its app around it.
public enum RectangleHost {
    public static let isEmbedded = true
    /// Upstream's version and build, which would otherwise be read from Brol's Info.plist.
    public static let upstreamVersion = "2.0.7"
    public static let upstreamBuild = "114"

    private static let suspended = Atomic<Bool>(true)

    /// Written only by `start` and `stop`.
    public internal(set) static var isSuspended: Bool {
        get { suspended.load(ordering: .relaxed) }
        set { suspended.store(newValue, ordering: .relaxed) }
    }

    @MainActor static let appDelegate = AppDelegate()
    @MainActor private static var startedMenu: NSMenu?

    /// Rectangle's four settings tabs, for the host's own window. Only while started.
    @MainActor public static func settingsPanes() -> [(title: String, controller: NSViewController)] {
        SettingsTabViewController.Tab.allCases.map { ($0.label, $0.makeViewController()) }
    }

    /// Needs Accessibility. Returns Rectangle's menu: window actions, ignore, settings, logging.
    @MainActor public static func start() -> NSMenu {
        isSuspended = false
        if let menu = startedMenu {
            RectangleHooks.resume()
            Notification.Name.configImported.post()
            return menu
        }
        let menu = NSMenu(title: "Rectangle")
        appDelegate.startEmbedded(menu: menu)
        // The settings are in the host's window, not one of Rectangle's own.
        menu.items.filter { $0.action == #selector(AppDelegate.openPreferences(_:)) }.forEach { $0.isHidden = true }
        startedMenu = menu
        return menu
    }

    /// Removes hot keys, monitors, event taps and timers. The managers stay, idle.
    @MainActor public static func stop() {
        guard startedMenu != nil, !isSuspended else { return }
        isSuspended = true
        // Makes every manager re-read its settings, and each now finds itself suspended.
        Notification.Name.configImported.post()
        LayoutHelperManager.refreshMonitoring()
        RectangleHooks.suspend()
    }
}

/// Stands in for Sparkle: Brol has its own updates. The settings code calls these optionally,
/// on an updater that is never created.
final class SPUStandardUpdaterController {
    final class Updater {
        var automaticallyChecksForUpdates = false
    }

    let updater = Updater()

    init(updaterDelegate: Any?, userDriverDelegate: Any?) {}

    func checkForUpdates(_ sender: Any?) {}
}
