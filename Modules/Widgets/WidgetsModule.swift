import AppKit
import BrolKit

/// My Widgets' Mac side inside Brol: the settings window and the Claude usage refresh. The widgets themselves
/// are Brol's widget extension. Settings live in MyWidgets' own App Group container, shared with the standalone app.
public final class WidgetsModule: BrolModule {
    public let id = "Widgets"
    public let title = "Widgets"
    public let standaloneApps = [StandaloneApp(bundleID: "com.motscousus.MyWidgets", name: "My Widgets")]
    public var onChange: () -> Void = {}
    public let symbol = "square.grid.2x2"
    public let summary = "My Widgets: wind, tides, webcams and Claude usage."

    static let standaloneID = "com.motscousus.MyWidgets"

    private var session: WidgetsSession?

    public init() {}

    public func start() throws {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.standaloneID).isEmpty else {
            throw WidgetsError.standaloneRunning
        }
        guard WidgetsSharing.isUsable(appGroup: BuildConfig.appGroup) else { throw WidgetsError.notSigned }
        session = WidgetsSession()
    }

    public func stop() {
        session?.stop()
        session = nil
    }

    public func makeSettingsViewController() -> NSViewController? {
        session?.makeSettingsViewController()
    }

    public func menuItems() -> [NSMenuItem] {
        session?.menuItems() ?? []
    }
}

enum WidgetsError: LocalizedError {
    case standaloneRunning
    case notSigned

    var errorDescription: String? {
        switch self {
        case .standaloneRunning: "quit My Widgets first"
        case .notSigned: "needs a build signed with a team identity"
        }
    }
}
