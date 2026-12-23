import AppKit
import BrolKit
import SwiftUI
import WidgetKit

/// The running widgets module: the usage refresh timer and the settings window.
@MainActor
final class WidgetsSession {
    private let model = UsageAppModel()
    private var window: NSWindow?

    func stop() {
        model.stop()
        window?.close()
        window = nil
    }

    func menuItems() -> [NSMenuItem] {
        [usageItem(),
         ActionItem("Widget Settings…") { [weak self] in self?.showSettings() },
         ActionItem("Reload All Widgets") { WidgetCenter.shared.reloadAllTimelines() }]
    }

    /// The standalone app's menu bar panel, as a submenu.
    private func usageItem() -> NSMenuItem {
        let best = model.snapshot.flatMap { Ranking.best($0.accounts) }
        let item = NSMenuItem(title: best.map { "Claude Usage: use \($0.cli)" } ?? "Claude Usage",
                              action: nil, keyEquivalent: "")
        let panel = NSHostingView(rootView: PanelView(model: model))
        panel.frame = NSRect(origin: .zero, size: panel.fittingSize)
        let content = NSMenuItem()
        content.view = panel
        let submenu = NSMenu()
        submenu.addItem(content)
        item.submenu = submenu
        return item
    }

    private func showSettings() {
        EditMenu.ensureInstalled()
        let window = self.window ?? makeWindow()
        self.window = window
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
    }

    private func makeWindow() -> NSWindow {
        let window = NSWindow(contentViewController: NSHostingController(rootView: SettingsRoot(model: model)))
        window.title = "My Widgets"
        window.styleMask = [.titled, .closable, .miniaturizable]
        window.isReleasedWhenClosed = false
        window.center()
        return window
    }
}

private struct SettingsRoot: View {
    let model: UsageAppModel
    @State private var selection: SettingsTab = .windguru

    var body: some View {
        MainWindowView(model: model, selection: $selection)
    }
}
