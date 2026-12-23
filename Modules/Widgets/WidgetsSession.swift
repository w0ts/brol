import AppKit
import BrolKit
import SwiftUI
import WidgetKit

/// The running widgets module: the usage refresh timer and the settings.
@MainActor
final class WidgetsSession {
    private let model = UsageAppModel()
    func stop() {
        model.stop()
    }

    /// My Widgets' own settings window content, shown as the module's pane.
    func makeSettingsViewController() -> NSViewController {
        SettingsControllers.hosting(
            ScrollView { SettingsRoot(model: model).frame(maxWidth: .infinity) }
        )
    }

    func menuItems() -> [NSMenuItem] {
        [usageItem(),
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
}

private struct SettingsRoot: View {
    let model: UsageAppModel
    @State private var selection: SettingsTab = .windguru

    var body: some View {
        MainWindowView(model: model, selection: $selection)
    }
}
