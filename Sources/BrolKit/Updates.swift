import AppKit
import AppUpdater

/// Installing and updating Brol. How it works is in w0ts/mac-app-kit, shared by the w0ts apps.
@MainActor
public final class Updates {
    private static let source = UpdateSource(
        name: "Brol", repo: "w0ts/brol", zipPrefix: "Brol-", settingKey: "brol.checkForUpdates"
    )
    private let updater = Updater(source)

    public init() {}

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }

    /// Call first at launch. True: this Brol only installs itself (from the disk image, say), and quits then.
    public static func takesOver() -> Bool { AppInstaller.takesOver(source) }

    public var isEnabled: Bool { updater.isEnabled }
    public func toggle() { updater.toggle() }

    /// "Update to Brol 0.3.0" for the top of the menu, only when there is a newer version.
    public func menuItem() -> NSMenuItem? { updater.updateItem() }

    public func appLaunched() {
        if AppInstaller.isInstalled(Self.source) { WidgetKeeper.appLaunched() }
        updater.start()
    }

    /// Call as the last thing before quitting.
    public func appQuits() {
        if AppInstaller.isInstalled(Self.source) { WidgetKeeper.appQuits() }
    }
}
