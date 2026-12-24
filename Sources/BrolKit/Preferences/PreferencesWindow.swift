import AppKit
import SwiftUI

/// Brol's one settings window: a sidebar with General and one pane per module.
@MainActor
public final class PreferencesWindow: NSObject, NSWindowDelegate {
    private static let size = NSSize(width: 940, height: 760)
    private static let sidebarWidth: CGFloat = 210

    private let model: PreferencesModel
    private let content: PreferencesContentController
    private var window: NSWindow?
    /// Catches what nothing announces: a permission granted in System Settings, a file changed elsewhere.
    private var timer: Timer?

    public init(host: any PreferencesHost) {
        model = PreferencesModel(host: host)
        content = PreferencesContentController(model: model)
        super.init()
        model.onChange = { [weak self] in self?.update() }
    }

    /// Brings the window to the front, on `pane` when given.
    public func show(_ pane: PaneID? = nil) {
        EditMenu.ensureInstalled()
        let window = self.window ?? makeWindow()
        self.window = window
        if let pane { model.selection = pane }
        // An accessory app is not frontmost by itself, and its window would open behind.
        NSApp.activate()
        window.makeKeyAndOrderFront(nil)
        window.orderFrontRegardless()
        model.refresh()
        startTimer()
    }

    /// Call when a module changed. Does nothing while the window is closed.
    public func refresh() {
        guard window?.isVisible == true else { return }
        model.refresh()
    }

    public func windowDidBecomeKey(_ notification: Notification) {
        model.refresh()
    }

    public func windowWillClose(_ notification: Notification) {
        timer?.invalidate()
        timer = nil
        content.reset()
    }

    private func update() {
        guard let window, window.isVisible else { return }
        window.title = model.selected?.title ?? "General"
        content.update()
    }

    private func startTimer() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            Task { await NotificationAccess.refresh() }
            MainActor.assumeIsolated { self?.refresh() }
        }
    }

    private func makeWindow() -> NSWindow {
        let split = NSSplitViewController()
        let list = NSHostingController(rootView: PreferencesSidebar(model: model))
        list.sizingOptions = []
        let sidebar = NSSplitViewItem(sidebarWithViewController: list)
        sidebar.minimumThickness = Self.sidebarWidth
        sidebar.maximumThickness = Self.sidebarWidth
        sidebar.canCollapse = false
        split.addSplitViewItem(sidebar)
        split.addSplitViewItem(NSSplitViewItem(viewController: content))

        let window = NSWindow(contentViewController: split)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.setContentSize(Self.size)
        window.contentMinSize = NSSize(width: Self.size.width, height: 600)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.center()
        return window
    }
}
