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
        model.hideDetails()
        #expect(!model.isDetailed)
    }

    @Test func aStoppedModelStaysStopped() async {
        let model = MonitorModel()
        await model.showDetails()
        #expect(!model.isDetailed)
        #expect(model.reading == nil)
    }

    /// As high as its cards, or as the screen allows.
    @Test(arguments: [CGFloat(2_000), 500]) func panelFitsTheScreen(room: CGFloat) async throws {
        let model = MonitorModel()
        model.start()
        defer { model.stop() }
        while model.reading == nil { try await Task.sleep(for: .milliseconds(50)) }
        await model.showDetails()
        let reading = try #require(model.reading)
        let cards = NSHostingView(rootView: MonitorPanel(reading: reading, history: model.history)).fittingSize.height
        let view = NSHostingView(rootView: LivePanel(model: model, room: room))
        // Never ordered in: nothing appears on the screen.
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 400), styleMask: .borderless, backing: .buffered, defer: true)
        window.contentView = view
        for _ in 0..<20 {
            view.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .milliseconds(20))
        }
        #expect(cards > 500)
        #expect(abs(view.fittingSize.height - min(room, cards)) < 2)
        #expect(view.fittingSize.width == MonitorPanel.width)
    }
}
