import AppKit
import BrolKit

/// Caps Canaveral inside Brol. It reads and writes the standalone app's settings and picks, so only one of the
/// two may run at a time.
public final class LauncherModule: BrolModule {
    public let id = "Launcher"
    public let title = "Launcher"
    public let standaloneApps = [StandaloneApp(bundleID: "io.github.w0ts.caps-canaveral", name: "Caps Canaveral")]
    public var onChange: () -> Void = {}
    public let symbol = "paperplane"
    public let summary = "Caps Canaveral: type a few letters, open the app."

    static let standaloneID = "io.github.w0ts.caps-canaveral"

    private var session: LauncherSession?

    public init() {}

    public func start() throws {
        guard !Self.standaloneIsRunning else { throw LauncherError.standaloneRunning }
        guard let defaults = UserDefaults(suiteName: Self.standaloneID) else { throw LauncherError.noSettings }
        Preferences.defaults = defaults
        session = try LauncherSession()
    }

    public func stop() {
        session?.stop(restoreCapsLock: !Self.standaloneIsRunning)
        session = nil
    }

    public func menuItems() -> [NSMenuItem] {
        session.map(LauncherMenu.items) ?? []
    }

    public func makeSettingsViewController() -> NSViewController? {
        session.map { SettingsControllers.hosting(LauncherSettingsView(session: $0)) }
    }

    private static var standaloneIsRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: standaloneID).isEmpty
    }
}

enum LauncherError: LocalizedError {
    case standaloneRunning
    case noSettings

    var errorDescription: String? {
        switch self {
        case .standaloneRunning: "quit Caps Canaveral first"
        case .noSettings: "Caps Canaveral's settings cannot be opened"
        }
    }
}
