import AppKit
import BrolKit
import ClaudeVoice
import Clipboard
import Launcher
import MicMute
import MiddleClick
import ServiceManagement
import Widgets
import Windows

/// The shell: one menu bar icon, one menu, one section per running module.
@main
@MainActor
final class BrolApp: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let registry = ModuleRegistry(modules: [
        MicMuteModule(), LauncherModule(), ClaudeVoiceModule(), WidgetsModule(),
        WindowsModule(), ClipboardModule(), MiddleClickModule(),
    ])
    private let quitter = StandaloneQuitter(processes: WorkspaceProcesses())
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []
    private var appLaunches: NSKeyValueObservation?

    static func main() {
        let app = NSApplication.shared
        let delegate = BrolApp()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.delegate = self
        item.menu = menu
        statusItem = item
        EditMenu.ensureInstalled()
        for module in registry.modules {
            module.onChange = { [weak self] in self?.refreshIcon() }
        }
        Task {
            await startEnabledModules()
            watchForStandaloneApps()
        }
        refreshIcon()
        quitOnSignals()
    }

    func applicationWillTerminate(_ notification: Notification) {
        registry.stopAll()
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
        let fromModule = registry.modules.filter(registry.isRunning).compactMap(\.statusImage).first
        let plain = NSImage(systemSymbolName: "shippingbox", accessibilityDescription: "Brol")
        statusItem?.button?.image = fromModule ?? plain
    }

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for module in registry.modules where registry.isRunning(module) {
            let items = module.menuItems()
            guard !items.isEmpty else { continue }
            menu.addItem(NSMenuItem.sectionHeader(title: module.title))
            items.forEach(menu.addItem)
        }
        menu.addItem(.separator())
        menu.addItem(modulesItem())
        let login = item("Open at Login", #selector(toggleLoginItem))
        login.state = SMAppService.mainApp.status == .enabled ? .on : .off
        menu.addItem(login)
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
        parent.submenu = submenu
        return parent
    }

    private func item(_ title: String, _ action: Selector, key: String = "") -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func toggleModule(_ sender: NSMenuItem) {
        guard let module = registry.modules.first(where: { $0.id == sender.representedObject as? String }) else { return }
        guard !registry.isEnabled(module) else {
            registry.setEnabled(module, false)
            return refreshIcon()
        }
        Task { await switchOn(module) }
    }

    /// The old apps come back through their login items, so this is asked at every launch too.
    private func startEnabledModules() async {
        for module in registry.modules where registry.isEnabled(module) {
            await switchOn(module)
        }
    }

    /// Switches the module on, or off when the user keeps its standalone app.
    private func switchOn(_ module: any BrolModule) async {
        let cleared = await clearStandaloneApps(for: module)
        registry.setEnabled(module, cleared)
        refreshIcon()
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

    @objc private func toggleLoginItem() {
        let service = SMAppService.mainApp
        do {
            if service.status == .enabled { try service.unregister() } else { try service.register() }
        } catch {
            NSApp.activate()
            NSAlert(error: error).runModal()
        }
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
