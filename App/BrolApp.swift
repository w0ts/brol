import AppKit
import Backups
import BrolKit
import ClaudeVoice
import Cleanup
import Clipboard
import DarkMode
import Gestures
import Launcher
import Logitech
import MicMute
import MiddleClick
import Murmuration
import Monitor
import ServiceManagement
import Widgets
import Windows

/// The shell: one menu bar icon, one menu, one section per running module.
@main
@MainActor
final class BrolApp: NSObject, NSApplicationDelegate, NSMenuDelegate, PreferencesHost {
    private let registry = ModuleRegistry(modules: [
        MicMuteModule(), LauncherModule(), ClaudeVoiceModule(), WidgetsModule(),
        WindowsModule(), ClipboardModule(), MiddleClickModule(),
        LogitechModule(), GesturesModule(), BackupsModule(), CleanupModule(), MonitorModule(), DarkModeModule(),
        MurmurationModule(),
    ])
    private let quitter = StandaloneQuitter(processes: WorkspaceProcesses())
    private let updates = Updates()
    private var statusItem: NSStatusItem?
    /// The widest title of any tab, measured each time the menu opens.
    private var menuTitleWidth: CGFloat = 0
    /// How many items stay at the top when another tab is picked: the update, if any, and the tabs.
    private var fixedItems = 0
    private var signalSources: [DispatchSourceSignal] = []
    private var appLaunches: NSKeyValueObservation?
    private var permissionRetry = PermissionRetry()
    private var permissionWait: Task<Void, Never>?
    /// Modules being switched on, maybe with a question open; another switch for them is ignored meanwhile.
    private var switching: Set<String> = []
    private lazy var preferences = PreferencesWindow(host: self)
    private lazy var notificationClicks = NotificationClicks(modules: modules.map(\.id)) { [weak self] in
        self?.preferences.show($0)
    }

    var modules: [any BrolModule] { registry.modules }
    var opensAtLogin: Bool { SMAppService.mainApp.status == .enabled }
    var checksForUpdates: Bool { updates.isEnabled }

    static func main() {
        let app = NSApplication.shared
        let delegate = BrolApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if Updates.takesOver() { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        EditMenu.ensureInstalled()
        for module in registry.modules {
            module.onChange = { [weak self] in self?.moduleChanged() }
            module.connectSettings { [weak self] in self?.preferences.show(.module(module.id)) }
        }
        Task {
            await startEnabledModules()
            watchForStandaloneApps()
        }
        notificationClicks.listen()
        refreshIcon()
        quitOnSignals()
        updates.appLaunched()
    }

    /// Opening Brol again while it runs: the way in when its icon does not show, behind the notch or switched off.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        // No icon was made: this Brol only installs itself.
        if statusItem != nil { preferences.show() }
        return false
    }

    func applicationWillTerminate(_ notification: Notification) {
        registry.stopAll()
        updates.appQuits()
    }

    /// `kill` goes through applicationWillTerminate too, so remaps and event taps are undone.
    private func quitOnSignals() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { MainActor.assumeIsolated { NSApp.terminate(nil) } }
            source.resume()
            signalSources.append(source)
        }
    }

    private func refreshIcon() {
        let fromModule = StatusIcon.image(of: registry.modules.filter(registry.isRunning))
        let plain = NSImage(named: "BrolMenu")
        plain?.accessibilityDescription = "Brol"
        statusItem?.button?.image = fromModule ?? plain
    }

    private func moduleChanged() {
        refreshIcon()
        preferences.refresh()
    }

    func snapshot(of module: any BrolModule) -> ModuleSnapshot {
        let running = registry.isRunning(module)
        return ModuleSnapshot(
            id: module.id, title: module.title, symbol: module.symbol, summary: module.summary,
            permissions: module.permissions, isEnabled: registry.isEnabled(module), isRunning: running,
            isPending: switching.contains(module.id), failure: registry.failures[module.id],
            canEdit: module.canEditSettings(whileRunning: running)
        )
    }

    func setModule(_ id: String, enabled: Bool) {
        guard let module = registry.modules.first(where: { $0.id == id }), !switching.contains(id) else { return }
        guard enabled else {
            registry.setEnabled(module, false)
            return moduleChanged()
        }
        Task { await switchOn(module) }
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        let sections = registry.modules.filter(registry.isRunning).map { (module: $0, items: $0.menuItems()) }
            .filter { MenuTabs.hasActions($0.items) }
        let tabbed = sections.map(\.module)
        menuTitleWidth = MenuWidth.widest(of: sections.flatMap(\.items))
        if let update = updates.menuItem() {
            menu.addItem(update)
            menu.addItem(.separator())
        }
        fixedItems = menu.numberOfItems
        let remembered = UserDefaults.standard.string(forKey: MenuTabs.key)
        if let selected = MenuTabs.selected(among: tabbed.map(\.id), remembered: remembered) {
            let tabs = NSMenuItem()
            tabs.view = ModuleTabsView(modules: tabbed, selected: selected) { [weak self, weak menu] id in
                UserDefaults.standard.set(id, forKey: MenuTabs.key)
                if let menu { self?.showSection(id, in: menu) }
            }
            menu.addItem(tabs)
            fixedItems = menu.numberOfItems
            showSection(selected, in: menu)
        } else {
            showSection(nil, in: menu)
        }
    }

    /// Replaces everything under the fixed items, so that the open menu follows the picked tab.
    private func showSection(_ id: String?, in menu: NSMenu) {
        while menu.numberOfItems > fixedItems { menu.removeItem(at: fixedItems) }
        if let module = registry.modules.first(where: { $0.id == id }) {
            menu.addItem(NSMenuItem.sectionHeader(title: module.title))
            module.menuItems().forEach(menu.addItem)
            menu.addItem(.separator())
        }
        menu.addItem(item("Preferences…", #selector(showPreferences), key: ","))
        menu.addItem(modulesItem())
        menu.addItem(item("Quit Brol", #selector(quit), key: "q"))
    }

    private func modulesItem() -> NSMenuItem {
        let submenu = NSMenu()
        for module in registry.modules {
            let toggle = item(module.title, #selector(toggleModule(_:)))
            toggle.representedObject = module.id
            toggle.state = registry.isEnabled(module) ? .on : .off
            if let failure = registry.failures[module.id] {
                toggle.title = "⚠︎ \(module.title): \(failure)"
            }
            submenu.addItem(toggle)
        }
        let parent = NSMenuItem(title: "Modules", action: nil, keyEquivalent: "")
        parent.attributedTitle = MenuWidth.reserving(menuTitleWidth, after: parent.title)
        parent.submenu = submenu
        return parent
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleModule(_ sender: NSMenuItem) {
        guard let id = sender.representedObject as? String,
              let module = registry.modules.first(where: { $0.id == id }) else { return }
        setModule(id, enabled: !registry.isEnabled(module))
    }

    @objc private func showPreferences() {
        preferences.show()
    }

    /// The old apps come back through their login items, so this is asked at every launch too.
    private func startEnabledModules() async {
        for module in registry.modules where registry.isEnabled(module) {
            await switchOn(module)
        }
    }

    /// Switches the module on, or off when the user keeps its standalone app.
    private func switchOn(_ module: any BrolModule) async {
        guard switching.insert(module.id).inserted else { return }
        preferences.refresh()
        let cleared = await clearStandaloneApps(for: module)
        switching.remove(module.id)
        registry.setEnabled(module, cleared)
        moduleChanged()
        if registry.failures[module.id] != nil { retryWhenPermitted(module) }
    }

    /// macOS tells nobody when a permission is granted, so it is looked up while a module waits for one.
    private func retryWhenPermitted(_ module: any BrolModule) {
        permissionRetry.failed(module.id, needing: module.permissions, isGranted: { $0.isGranted })
        guard permissionWait == nil, !permissionRetry.isEmpty else { return }
        permissionWait = Task { [weak self] in
            while let self, !permissionRetry.isEmpty {
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                for id in permissionRetry.ready(isGranted: { $0.isGranted }) {
                    guard let module = modules.first(where: { $0.id == id }),
                          registry.isEnabled(module), !registry.isRunning(module) else { continue }
                    await switchOn(module)
                }
            }
            self?.permissionWait = nil
        }
    }

    /// Not the workspace's launch notification: it is not posted for menu bar apps.
    private func watchForStandaloneApps() {
        appLaunches = NSWorkspace.shared.observe(\.runningApplications) { [weak self] _, _ in
            Task { @MainActor in self?.standaloneAppsMayHaveStarted() }
        }
    }

    private func standaloneAppsMayHaveStarted() {
        for module in registry.modules where registry.isRunning(module) && !module.pausesForStandaloneApps {
            guard !quitter.running(among: module.standaloneApps).isEmpty else { continue }
            // Off first, so that the two never run side by side while the question is open.
            registry.setEnabled(module, false)
            Task { await switchOn(module) }
        }
    }

    /// True when nothing stands in the way: no standalone app runs, or the user let Brol quit it.
    private func clearStandaloneApps(for module: any BrolModule) async -> Bool {
        let running = quitter.running(among: module.standaloneApps)
        guard !running.isEmpty else { return true }
        let names = running.map(\.name).joined(separator: ", ")
        guard confirm("\(names) is running", "Brol can quit it and switch on \(module.title).", "Quit \(names)") else {
            return false
        }
        let left = await quitter.quit(running)
        guard left.isEmpty else {
            confirm("\(left.map(\.name).joined(separator: ", ")) did not quit", "\(module.title) stays off.", "OK")
            return false
        }
        return true
    }

    @discardableResult
    private func confirm(_ title: String, _ message: String, _ action: String) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.addButton(withTitle: action)
        if action != "OK" { alert.addButton(withTitle: "Not Now") }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }

    func toggleOpenAtLogin() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    func toggleUpdateCheck() {
        updates.toggle()
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
