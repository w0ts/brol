import AppKit
@testable import Monitor
import SwiftUI
import Testing

@MainActor
@Suite(.timeLimit(.minutes(1)))
struct PanelTests {
    /// The panel must not open half filled and then grow.
    @Test func detailsAreThereWhenThePanelOpens() async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        while model.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        #expect(model.reading?.disk == nil)
        await model.showDetails()
        #expect(model.isDetailed)
        #expect(model.reading?.disk != nil)
        #expect(model.reading?.cpu.loadAverages.count == 3)
        model.hideDetails()
        #expect(!model.isDetailed)
    }

    /// The battery's own panel opens with its rows filled in.
    @Test func thePanelOfOneSectionOpensWithItsDetails() async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        while model.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        await model.showDetails(of: .battery)
        #expect(model.section == .battery)
        #expect(model.details != nil)
        model.hideDetails()
        #expect(model.section == nil)
    }

    /// Pointing at the disk card shows the apps at once, without a wait for two looks.
    @Test func theAppsUsingTheDiskAreKnownBeforeItsSubPanelOpens() async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        try await Task.sleep(for: .seconds(3))
        model.select(.disk)
        while model.details == nil { try await Task.sleep(for: .milliseconds(20)) }
        #expect(model.details?.processes != nil)
    }

    @Test func theAppsUsingEnergyAreKnownWhenTheBatteryPanelOpens() async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        try await Task.sleep(for: .seconds(3))
        await model.showDetails(of: .battery)
        #expect(model.details?.processes != nil)
    }

    /// The flow is there when the panel opens, and what each part uses well before a second is over.
    @Test func thePowerDoesNotKeepOneWaiting() async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        while model.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        await model.showDetails(of: .battery)
        // A Mac without these sensors, as a virtual one.
        guard let first = model.details?.power, first.battery != nil else { return }
        #expect(first.own != nil)
        let opened = ContinuousClock.now
        while model.details?.isMeasuringPower != false { try await Task.sleep(for: .milliseconds(10)) }
        #expect(ContinuousClock.now - opened < .seconds(1))
        #expect(model.details?.power?.parts.contains { $0.id == PowerUse.Name.cpu && $0.watts > 0 } == true)
    }

    @Test func pausesWhileTheDisplaysAreOff() {
        let center = NotificationCenter()
        var heard: [String] = []
        let screens = ScreenSleep(center: center, onSleep: { heard.append("off") }, onWake: { heard.append("on") })
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        center.post(name: NSWorkspace.screensDidWakeNotification, object: nil)
        screens.stop()
        center.post(name: NSWorkspace.screensDidSleepNotification, object: nil)
        #expect(heard == ["off", "on"])
    }

    /// As when the displays come on again.
    @Test func aStoppedModelStartsAgain() async throws {
        let model = MonitorModel()
        var count = 0
        model.onReading = { _ in count += 1 }
        model.start()
        while count == 0 { try await Task.sleep(for: .milliseconds(50)) }
        model.stop()
        let before = count
        try await Task.sleep(for: .seconds(2))
        #expect(count == before)
        model.start()
        defer { model.stop() }
        while count == before { try await Task.sleep(for: .milliseconds(50)) }
    }

    @Test func aStoppedModelStaysStopped() async {
        let model = MonitorModel()
        await model.showDetails()
        #expect(!model.isDetailed)
        #expect(model.reading == nil)
    }

    /// As high as its cards, or as the screen allows; and always under the menu bar.
    @Test(arguments: [CGFloat(2_000), 500]) func panelHangsUnderTheMenuBar(room: CGFloat) async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        while model.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        await model.showDetails()
        let reading = try #require(model.reading)
        let cards = NSHostingView(rootView: MonitorPanel(reading: reading, history: model.history)).fittingSize.height
        // Never ordered in: nothing appears on the screen.
        let panel = GlassPanel(LivePanel(model: model))
        let screen = CGRect(x: 0, y: 0, width: 1_000, height: room), item = CGRect(x: 700, y: room, width: 60, height: 33)
        for _ in 0..<5 {
            panel.fit { PanelPlace.main(height: $0, width: MonitorPanel.width, item: item, screen: screen) }
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(cards > 500)
        #expect(panel.window.frame.maxY == room)
        #expect(abs(panel.window.frame.height - min(room, cards)) < 2)
        #expect(panel.window.frame.width == MonitorPanel.width)
    }
}
