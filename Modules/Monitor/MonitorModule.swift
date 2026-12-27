import AppKit
import BrolKit

/// The machine at a glance: load, temperatures, clocks, memory, disk, network, fans and battery.
/// The one module with a menu bar item of its own, because its live bars are the point (CLAUDE.md).
public final class MonitorModule: BrolModule {
    public let id = "Monitor"
    public let title = "System Monitor"
    public var onChange: () -> Void = {}
    public let symbol = "gauge.with.dots.needle.50percent"
    public let summary = "CPU, GPU, memory, disk, network, fans and battery, with live bars in the menu bar."

    private var model: MonitorModel?
    private var statusItem: StatusItem?
    private var screens: ScreenSleep?

    public init() {}

    public func start() throws {
        guard model == nil else { return }
        let model = MonitorModel()
        statusItem = StatusItem(model: model)
        self.model = model
        model.start()
        screens = ScreenSleep(onSleep: { [weak self] in
            self?.statusItem?.close()
            self?.model?.stop()
        }, onWake: { [weak self] in self?.model?.start() })
    }

    public func stop() {
        screens?.stop()
        screens = nil
        model?.stop()
        statusItem?.remove()
        statusItem = nil
        model = nil
    }

    public func menuItems() -> [NSMenuItem] { [] }
}
