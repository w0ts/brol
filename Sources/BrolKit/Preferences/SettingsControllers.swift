import AppKit
import SwiftUI

/// Building blocks for a module's `makeSettingsViewController`.
@MainActor
public enum SettingsControllers {
    /// A SwiftUI pane. It takes the size the window gives it and scrolls itself (a Form, a ScrollView).
    public static func hosting(_ view: some View) -> NSViewController {
        let controller = NSHostingController(rootView: view)
        controller.sizingOptions = []
        return controller
    }

    /// Several panes behind a segmented control, for settings that come with their own tabs.
    public static func tabs(_ panes: [(title: String, controller: NSViewController)]) -> NSViewController {
        let tabs = NSTabViewController()
        tabs.tabStyle = .segmentedControlOnTop
        tabs.canPropagateSelectedChildViewControllerTitle = false
        for pane in panes {
            let item = NSTabViewItem(viewController: pane.controller)
            item.label = pane.title
            tabs.addTabViewItem(item)
        }
        return tabs
    }

    /// For a tool with a settings window of its own: a line of text and the button that opens it.
    public static func button(_ title: String, note: String, action: @escaping @MainActor () -> Void) -> NSViewController {
        hosting(VStack(alignment: .leading, spacing: 12) {
            Text(note).foregroundStyle(.secondary)
            Button(title) { action() }
            Spacer()
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading))
    }
}
