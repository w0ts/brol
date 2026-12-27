import AppKit
import SwiftUI

/// Two items in the menu bar: CPU, GPU and memory, which open the panel, and the battery, which opens its own. One panel
/// is open at a time.
@MainActor
final class StatusItem: NSObject {
    private let model: MonitorModel
    /// nil on a Mac without one. Made first: macOS puts each new item left of the last.
    private let battery = Sampler.battery().map { _ in NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength) }
    private let gauges = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    /// The item whose panel is open.
    private var opened: NSStatusItem?
    private var panel: GlassPanel<LivePanel>?
    /// Where the item was when the panel opened: its width changes with the battery's time, and an automatic menu bar
    /// takes it off the screen, but the panel stays.
    private var place: (item: CGRect, screen: CGRect)?
    private var shown: MenuBarImage?
    private var shownBattery: BatteryImage?
    private var isOpening = false
    private var isRemoved = false
    /// What closes the panel: clicks in other apps, clicks in Brol's other windows, and another space.
    private var closers: [Any] = []
    private var spaceChange: NSObjectProtocol?
    /// Time for the bars to get a click that macOS told of as one in another app.
    private static let ownClickDelay = Duration.milliseconds(150)
    private var outsideClicks = OutsideClicks()
    private lazy var side = SidePanel(model: model) { [weak self] in self?.launch($0) }

    init(model: MonitorModel) {
        self.model = model
        super.init()
        for (item, name) in [(gauges, "System Monitor"), (battery, "Battery")] {
            item?.button?.target = self
            item?.button?.action = #selector(toggle)
            item?.button?.toolTip = name
        }
        battery?.button?.imagePosition = .imageLeading
        battery?.button?.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        draw(nil)
        Sampler.battery().map(draw)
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
        [gauges, battery].compactMap { $0 }.forEach(NSStatusBar.system.removeStatusItem)
    }

    @objc private func toggle(_ sender: NSStatusBarButton) {
        let item = sender === battery?.button ? battery : gauges
        let wasOpen = opened
        if panel != nil { close() }
        guard let item, item !== wasOpen, !isOpening else { return }
        isOpening = true
        Task {
            await model.showDetails(of: item === battery ? .battery : nil)
            isOpening = false
            open(item)
        }
    }

    private func open(_ item: NSStatusItem) {
        guard !isRemoved, let button = item.button, let bar = button.window, let screen = bar.screen ?? .main else {
            return model.hideDetails()
        }
        place = (bar.convertToScreen(button.convert(button.bounds, to: nil)), screen.visibleFrame)
        opened = item
        if item === battery {
            panel = GlassPanel(LivePanel(model: model, only: .battery))
            model.onDetails = { [weak self] in
                Task { self?.fit() }
            }
        } else {
            panel = GlassPanel(LivePanel(model: model, onPoint: { [weak self] in self?.point(at: $0, card: $1) }))
        }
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
        outsideClicks = OutsideClicks()
        let elsewhere = NSEvent.addGlobalMonitorForEvents(matching: [clicks, .leftMouseUp, .rightMouseUp]) { [weak self] event in
            MainActor.assumeIsolated { self?.clickedOutside(isDown: clicks.contains(.init(type: event.type))) }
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

    private func clickedOutside(isDown: Bool) {
        let pointer = NSEvent.mouseLocation
        let isInMenuBar = NSScreen.screens.contains {
            NSMouseInRect(pointer, $0.frame, false) && pointer.y >= $0.visibleFrame.maxY
        }
        switch outsideClicks.answer(isDown: isDown, isInMenuBar: isInMenuBar) {
        case .stay: break
        case .close: close()
        case .closeUnlessDone:
            let open = panel
            Task {
                try? await Task.sleep(for: Self.ownClickDelay)
                if panel === open { close() }
            }
        }
    }

    /// The items are left out too: a click there closes the panel by itself.
    private func closeUnlessOwn(_ window: NSWindow?) {
        let own = [panel?.window, gauges.button?.window, battery?.button?.window].compactMap { $0 }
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

    private func launch(_ app: URL) {
        close()
        NSWorkspace.shared.openApplication(at: app, configuration: NSWorkspace.OpenConfiguration())
    }

    func close() {
        panel?.close()
        (panel, opened) = (nil, nil)
        side.close()
        model.onDetails = {}
        closers.forEach(NSEvent.removeMonitor)
        closers = []
        spaceChange.map(NSWorkspace.shared.notificationCenter.removeObserver)
        spaceChange = nil
        model.hideDetails()
    }

    private func draw(_ reading: Reading?) {
        reading?.battery.map(draw)
        guard let button = gauges.button else { return }
        let picture = MenuBarImage(reading)
        if let shown, picture.looksLike(shown) { return }
        shown = picture
        button.image = picture.image()
        button.setAccessibilityLabel(reading.map(Wording.menuBar) ?? "System Monitor")
    }

    private func draw(_ state: Reading.Battery) {
        guard let button = battery?.button else { return }
        let picture = BatteryImage(state)
        if picture != shownBattery {
            shownBattery = picture
            button.image = picture.image()
        }
        let title = Wording.batteryTitle(state)
        if button.title != title { button.title = title }
        let label = "Battery " + Wording.batteryDetail(state)
        if button.accessibilityLabel() != label { button.setAccessibilityLabel(label) }
    }
}

/// The panel with the model's latest values.
struct LivePanel: View {
    let model: MonitorModel
    /// What a sub panel shows, instead of the whole machine.
    var only: Section?
    var onPoint: (Section, CGRect) -> Void = { _, _ in }

    var body: some View {
        if let reading = model.reading, let only {
            DetailPanel(section: only, reading: reading, history: model.history, details: model.details, isAlone: true,
                        isRestOpen: model.isRestOpen, onRest: model.toggleRest)
        } else if let reading = model.reading {
            MonitorPanel(reading: reading, history: model.history, selected: model.section, onPoint: onPoint)
        } else {
            ProgressView().padding(40)
        }
    }
}
