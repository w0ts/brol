import AppKit
import SwiftUI

/// CPU, memory and the battery in the menu bar; a click opens the panel.
@MainActor
final class StatusItem: NSObject, NSPopoverDelegate {
    private let model: MonitorModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    private var shown: MenuBarImage?
    private var isOpening = false
    private var isRemoved = false
    /// What closes the panel: clicks in other apps, clicks in Brol's other windows, and another space.
    private var closers: [Any] = []
    private var spaceChange: NSObjectProtocol?
    private lazy var side = SidePanel(model: model) { [weak self] app in
        self?.popover.close()
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    init(model: MonitorModel) {
        self.model = model
        super.init()
        // Not .transient: that closes whenever another app is active, and a click up here does not activate Brol.
        popover.behavior = .applicationDefined
        popover.animates = false
        popover.delegate = self
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.toolTip = "System Monitor"
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        draw(nil)
        model.onReading = { [weak self] in self?.draw($0) }
    }

    func remove() {
        isRemoved = true
        model.onReading = { _ in }
        popover.close()
        cleanUp()
        NSStatusBar.system.removeStatusItem(item)
    }

    @objc private func toggle() {
        if popover.isShown { return popover.close() }
        guard !isOpening else { return }
        isOpening = true
        Task {
            await model.showDetails()
            isOpening = false
            open()
        }
    }

    private func open() {
        guard !isRemoved, let button = item.button else { return }
        let room = (button.window?.screen ?? .main)?.visibleFrame.height ?? .infinity
        popover.contentViewController = NSHostingController(rootView: LivePanel(model: model, room: room - 24) { [weak self] in
            self?.point(at: $0, card: $1)
        })
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown else { return cleanUp() }
        watchForClosing()
    }

    private func watchForClosing() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] _ in
            MainActor.assumeIsolated { self?.popover.close() }
        }
        let inBrol = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated { self?.closeUnlessOwn(event.window) }
            return event
        }
        closers = [elsewhere, inBrol].compactMap { $0 }
        spaceChange = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.popover.close() } }
    }

    /// The bars are left out too: a click there closes the panel by itself.
    private func closeUnlessOwn(_ window: NSWindow?) {
        let own = [popover.contentViewController?.view.window, item.button?.window].compactMap { $0 }
        if !own.contains(where: { $0 === window }), !side.contains(window) { popover.close() }
    }

    private func point(at section: Section, card: CGRect) {
        guard popover.isShown, let window = popover.contentViewController?.view.window, model.section != section else { return }
        model.select(section)
        model.onDetails = { [weak self] in
            // After SwiftUI took the new content in.
            Task { self?.side.fit() }
        }
        side.show(beside: window, card: card)
    }

    func popoverDidClose(_ notification: Notification) { cleanUp() }

    private func cleanUp() {
        side.close()
        model.onDetails = {}
        closers.forEach(NSEvent.removeMonitor)
        closers = []
        spaceChange.map(NSWorkspace.shared.notificationCenter.removeObserver)
        spaceChange = nil
        model.hideDetails()
        popover.contentViewController = nil
    }

    private func draw(_ reading: Reading?) {
        guard let button = item.button else { return }
        let picture = MenuBarImage(reading)
        if picture != shown {
            shown = picture
            button.image = picture.image()
        }
        let title = reading?.battery.map(Wording.batteryTitle) ?? ""
        if button.title != title { button.title = title }
        button.setAccessibilityLabel(reading.map(Wording.menuBar) ?? "System Monitor")
    }
}

/// The panel with the model's latest values; it scrolls on a screen that is too low for it.
struct LivePanel: View {
    let model: MonitorModel
    let room: CGFloat
    var onPoint: (Section, CGRect) -> Void = { _, _ in }
    @State private var height: CGFloat = 0

    var body: some View {
        if let reading = model.reading {
            ScrollView {
                MonitorPanel(reading: reading, history: model.history, selected: model.section, onPoint: onPoint)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            }
            .scrollBounceBehavior(.basedOnSize)
            .frame(width: MonitorPanel.width, height: height > 0 ? min(room, height) : room)
        } else {
            ProgressView().padding(40)
        }
    }
}
