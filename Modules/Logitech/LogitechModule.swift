import AppKit
import BrolKit
import IOKit.hid

/// Pairing, ratchet, battery warning and backlight for Logitech devices: what was needed of OpenLogi.
public final class LogitechModule: BrolModule {
    public let id = "Logitech"
    public let title = "Logitech"
    public let permissions: [ModulePermission] = [.inputMonitoring]
    public let standaloneApps = [
        StandaloneApp(bundleID: "org.openlogi.openlogi", name: "OpenLogi"),
        StandaloneApp(bundleID: "org.openlogi.agent", name: "OpenLogi Agent"),
        StandaloneApp(bundleID: "org.openlogi.overlay", name: "OpenLogi Overlay"),
    ]
    public var onChange: () -> Void = {}
    public let symbol = "keyboard.badge.ellipsis"
    public let summary = "Unifying and Bolt pairing, a wheel that stays in ratchet, battery warnings and keyboard backlight."

    /// Time for Bluetooth and the receiver to be back after the Mac wakes.
    private static let wakeDelay = Duration.seconds(3)

    private var engine: LogitechEngine?
    private var watcher: HIDWatcher?
    private var links: [String: IOHIDLink] = [:]
    private var wakeObserver: (any NSObjectProtocol)?
    private var accessDenied = false
    private let notifier = LowBatteryNotifier()
    private let menuTarget = MenuTarget()

    public init() {}

    public func start() throws {
        guard engine == nil else { return }
        let engine = LogitechEngine(defaults: .standard)
        engine.onChange = { [weak self] in self?.onChange() }
        engine.onLowBattery = { [notifier] device in notifier.warn(about: device) }
        let watcher = HIDWatcher(
            onAdd: { [weak self] found in self?.attach(found) },
            onRemove: { [weak self] id in self?.detach(id) }
        )
        self.engine = engine
        menuTarget.engine = engine
        self.watcher = watcher
        notifier.requestPermission()
        watcher.start()
        engine.startPolling()
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.engine?.refreshSoon(after: Self.wakeDelay) }
        }
    }

    public func stop() {
        if let wakeObserver { NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver) }
        wakeObserver = nil
        watcher?.stop()
        watcher = nil
        // Before the links close: the engine still has settings to give back.
        engine?.stop()
        engine = nil
        links.values.forEach { $0.close() }
        links = [:]
        accessDenied = false
    }

    public func makeSettingsViewController() -> NSViewController? {
        engine.map { SettingsControllers.hosting(LogitechSettingsView(engine: $0)) }
    }

    public func menuItems() -> [NSMenuItem] {
        guard let engine else { return [] }
        var items = engine.devices.map { note("\($0.name): \($0.batteryText)") }
        if items.isEmpty { items = [note("No Logitech device found")] }
        if accessDenied { items.append(action("Allow in Input Monitoring…", #selector(MenuTarget.allowInput))) }
        items += engine.devices.compactMap(backlightItem)
        return items
    }

    private func attach(_ found: HIDWatcher.Found) {
        guard links[found.id] == nil else { return }
        do {
            let link = try IOHIDLink(device: found.device)
            links[found.id] = link
            engine?.attach(id: found.id, productID: found.productID, link: link)
        } catch {
            if (error as? IOHIDLink.OpenError)?.isDenied == true { accessDenied = true }
            logitechLog("product \(String(found.productID, radix: 16)): \(error.localizedDescription)")
        }
        onChange()
    }

    private func detach(_ id: String) {
        engine?.detach(id: id)
        links.removeValue(forKey: id)?.close()
    }

    private func backlightItem(_ device: LogiDevice) -> NSMenuItem? {
        guard device.isOnline, let backlight = device.backlight else { return nil }
        let item = action("\(device.name) Backlight", #selector(MenuTarget.toggleBacklight(_:)))
        item.state = backlight.isOn ? .on : .off
        item.representedObject = device.id
        return item
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = menuTarget
        return item
    }

    private func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}

/// A menu item needs an Objective-C target.
@MainActor
private final class MenuTarget: NSObject {
    weak var engine: LogitechEngine?

    @objc func allowInput() {
        // Shows the system's prompt the first time; after that the user ticks Brol in System Settings.
        IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        if let url = ModulePermission.inputMonitoring.settingsURL { NSWorkspace.shared.open(url) }
    }

    @objc func toggleBacklight(_ sender: NSMenuItem) {
        guard let engine, let id = sender.representedObject as? String else { return }
        let isOn = engine.devices.first { $0.id == id }?.backlight?.isOn ?? false
        Task { await engine.setBacklight(.on(!isOn), for: id) }
    }
}
