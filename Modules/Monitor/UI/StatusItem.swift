import AppKit
import SwiftUI

/// CPU, memory and the battery in the menu bar; a click opens the panel.
@MainActor
final class StatusItem: NSObject {
    private let model: MonitorModel
    private let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private var panel: GlassPanel<LivePanel>?
    /// Where the item was when the panel opened: its width changes with the battery's time, and an automatic menu bar
    /// takes it off the screen, but the panel stays.
    private var place: (item: CGRect, screen: CGRect)?
    private var shown: MenuBarImage?
    private var isOpening = false
    private var isRemoved = false
    /// What closes the panel: clicks in other apps, clicks in Brol's other windows, and another space.
    private var closers: [Any] = []
    private var spaceChange: NSObjectProtocol?
    /// When the mouse went down for the click that closed the panel. macOS tells of a click on the bars as one in
    /// another app first, and then the bars get it too: it must not open the panel again.
    private var closingClick: TimeInterval?
    private lazy var side = SidePanel(model: model) { [weak self] app in
        self?.close()
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    init(model: MonitorModel) {
        self.model = model
        super.init()
        item.button?.target = self
        item.button?.action = #selector(toggle)
        item.button?.toolTip = "System Monitor"
        item.button?.imagePosition = .imageLeading
        item.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        draw(nil)
        model.onReading = { [weak self] reading in
            self?.draw(reading)
            // After SwiftUI took the new content in.
            Task { self?.fit() }
        }
    }

    func remove() {
        isRemoved = true
        model.onReading = { _ in }
        close()
        NSStatusBar.system.removeStatusItem(item)
    }

    @objc private func toggle() {
        let hasClosed = closingClick.map(Self.isLatestClick) ?? false
        closingClick = nil
        if panel != nil { return close() }
        guard !isOpening, !hasClosed else { return }
        isOpening = true
        Task {
            await model.showDetails()
            isOpening = false
            open()
        }
    }

    private static func isLatestClick(_ time: TimeInterval) -> Bool {
        let latest = ProcessInfo.processInfo.systemUptime
            - CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: .leftMouseDown)
        return abs(latest - time) < 0.1
    }

    private func open() {
        guard !isRemoved, let button = item.button, let bar = button.window, let screen = bar.screen ?? .main else {
            return model.hideDetails()
        }
        place = (bar.convertToScreen(button.convert(button.bounds, to: nil)), screen.visibleFrame)
        panel = GlassPanel(LivePanel(model: model) { [weak self] in self?.point(at: $0, card: $1) })
        fit()
        panel?.show()
        watchForClosing()
    }

    private func fit() {
        guard let place else { return }
        panel?.fit { PanelPlace.main(height: $0, width: MonitorPanel.width, item: place.item, screen: place.screen) }
    }

    private func watchForClosing() {
        let clicks: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated {
                self?.closingClick = event.timestamp
                self?.close()
            }
        }
        let inBrol = NSEvent.addLocalMonitorForEvents(matching: clicks) { [weak self] event in
            MainActor.assumeIsolated { self?.closeUnlessOwn(event.window) }
            return event
        }
        closers = [elsewhere, inBrol].compactMap { $0 }
        spaceChange = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in MainActor.assumeIsolated { self?.close() } }
    }

    /// The bars are left out too: a click there closes the panel by itself.
    private func closeUnlessOwn(_ window: NSWindow?) {
        let own = [panel?.window, item.button?.window].compactMap { $0 }
        if !own.contains(where: { $0 === window }), !side.contains(window) { close() }
    }

    private func point(at section: Section, card: CGRect) {
        guard let window = panel?.window, model.section != section else { return }
        model.select(section)
        model.onDetails = { [weak self] in
            // After SwiftUI took the new content in.
            Task { self?.side.fit() }
        }
        side.show(beside: window, card: card)
    }

    private func close() {
        panel?.close()
        panel = nil
        side.close()
        model.onDetails = {}
        closers.forEach(NSEvent.removeMonitor)
        closers = []
        spaceChange.map(NSWorkspace.shared.notificationCenter.removeObserver)
        spaceChange = nil
        model.hideDetails()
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

/// The panel with the model's latest values.
struct LivePanel: View {
    let model: MonitorModel
    var onPoint: (Section, CGRect) -> Void = { _, _ in }

    var body: some View {
        if let reading = model.reading {
            MonitorPanel(reading: reading, history: model.history, selected: model.section, onPoint: onPoint)
        } else {
            ProgressView().padding(40)
        }
    }
}
