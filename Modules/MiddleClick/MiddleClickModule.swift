import AppKit
import ApplicationServices
import BrolKit

/// A three-finger trackpad tap sends a middle click at the pointer.
public final class MiddleClickModule: BrolModule {
    public let id = "MiddleClick"
    public let title = "Middle Click"
    public let permissions: [ModulePermission] = [.accessibility]
    public var onChange: () -> Void = {}
    public let symbol = "computermouse"
    public let summary = "A three-finger trackpad tap sends a middle click at the pointer."

    /// Time for macOS to finish bringing a trackpad up after it appears or the Mac wakes.
    private static let settleDelay = Duration.seconds(2)

    private var listener: TrackpadListener?
    private var watcher: DeviceWatcher?
    private var reattach: Task<Void, Never>?

    public init() {}

    public func start() throws {
        guard listener == nil else { return }
        let listener = TrackpadListener(framework: try MultitouchFramework.load())
        let watcher = DeviceWatcher(
            onChange: { [weak self] in self?.scheduleAttach() },
            onSleep: { [weak self] in self?.suspend() }
        )
        try watcher.start()
        self.listener = listener
        self.watcher = watcher
        attach()
    }

    public func stop() {
        reattach?.cancel()
        reattach = nil
        watcher?.stop()
        watcher = nil
        listener?.detach()
        listener = nil
    }

    public func menuItems() -> [NSMenuItem] {
        let found = listener?.count ?? 0
        let status = found == 0 ? "No trackpad found" : "Three-finger tap: middle click"
        var items = [note(status)] + systemGestures().conflicts.map { note("⚠︎ \($0)") }
        if !AXIsProcessTrusted() {
            let allow = NSMenuItem(
                title: "Allow Control of the Mac…", action: #selector(AccessibilityRequest.ask), keyEquivalent: ""
            )
            allow.target = AccessibilityRequest.shared
            items.append(allow)
        }
        return items
    }

    public func canEditSettings(whileRunning running: Bool) -> Bool { true }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.hosting(MiddleClickSettingsView(module: self))
    }

    // MARK: - For the settings pane

    var tapSettings: TapSettings {
        TapPreferences.load(from: .standard)
    }

    /// Saved, and used from the next touch on.
    func setTapSettings(_ settings: TapSettings) {
        TapPreferences.save(settings, to: .standard)
        if listener != nil { attach() }
    }

    var conflicts: [String] { systemGestures().conflicts }

    private func attach() {
        listener?.attach(settings: tapSettings) { [weak self] tap in
            Task { @MainActor in self?.click(for: tap) }
        }
        onChange()
    }

    private func scheduleAttach() {
        reattach?.cancel()
        reattach = Task { [weak self] in
            do { try await Task.sleep(for: Self.settleDelay) } catch { return }
            self?.attach()
        }
    }

    private func suspend() {
        reattach?.cancel()
        listener?.detach()
    }

    private func click(for tap: Tap) {
        // A tap queued just before stop() must not click.
        guard listener != nil,
              !ClickPolicy.suppresses(
                  tap, buttonHeld: MiddleClickPoster.buttonHeld(),
                  secondsSinceClick: MiddleClickPoster.secondsSinceClick()
              )
        else { return }
        if !MiddleClickPoster.click() { NSLog("Brol MiddleClick: could not create the click events") }
    }

    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    private func systemGestures() -> SystemGestures {
        let domains = ["com.apple.AppleMultitouchTrackpad", "com.apple.driver.AppleBluetoothMultitouch.trackpad"]
            .compactMap(UserDefaults.init(suiteName:))
        return SystemGestures(
            threeFingerDrag: domains.contains { $0.bool(forKey: "TrackpadThreeFingerDrag") },
            threeFingerTap: domains.map { $0.integer(forKey: "TrackpadThreeFingerTapGesture") }.max() ?? 0
        )
    }
}

/// A menu item needs an Objective-C target.
@MainActor
private final class AccessibilityRequest: NSObject {
    static let shared = AccessibilityRequest()

    @objc func ask() {
        // The value of kAXTrustedCheckOptionPrompt, which Swift 6 cannot read as it is a mutable global.
        _ = AXIsProcessTrustedWithOptions(["AXTrustedCheckOptionPrompt": true] as CFDictionary)
    }
}
