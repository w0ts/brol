import AppKit
import ApplicationServices
import BrolKit
import Rectangle

/// Rectangle, compiled into Brol.
public final class WindowsModule: BrolModule {
    public let id = "Windows"
    public let title = "Windows"
    public let standaloneApps = [StandaloneApp(bundleID: "com.knollsoft.Rectangle", name: "Rectangle")]
    public let permissions: [ModulePermission] = [.accessibility]
    public var onChange: () -> Void = {}
    public let symbol = "macwindow.on.rectangle"
    public let summary = "Rectangle: move and resize windows with shortcuts and by dragging."

    /// Reused: a submenu can belong to only one item, and the shell re-adds items on every open.
    private let item = NSMenuItem(title: "Rectangle", action: nil, keyEquivalent: "")

    public init() {}

    public func start() throws {
        let running = !NSRunningApplication.runningApplications(withBundleIdentifier: RectangleStore.appDomain).isEmpty
        let trusted = AXIsProcessTrusted()
        if let problem = StartProblem.current(standaloneRunning: running, trusted: trusted) {
            if problem == .noAccessibility { promptForAccessibility() }
            throw problem
        }
        item.submenu = RectangleHost.start()
    }

    public func stop() {
        RectangleHost.stop()
    }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.tabs(RectangleHost.settingsPanes())
    }

    public func menuItems() -> [NSMenuItem] { [item] }

    private func promptForAccessibility() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 sees as unsafe shared state.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
