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
    private var statusItem: NSStatusItem?
    private var signalSources: [DispatchSourceSignal] = []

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
        for module in registry.modules {
            module.onChange = { [weak self] in self?.refreshIcon() }
        }
        registry.startEnabled()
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
        registry.setEnabled(module, !registry.isEnabled(module))
        refreshIcon()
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
