import AppKit
import SwiftUI

/// Tells when the pointer enters a card, also while another app is active; SwiftUI's own hover does not.
struct PointerArea: NSViewRepresentable {
    let onEnter: (CGRect) -> Void

    func makeNSView(context: Context) -> TrackingView { TrackingView() }
    func updateNSView(_ view: TrackingView, context: Context) { view.onEnter = onEnter }

    final class TrackingView: NSView {
        /// Crossing a card on the way to the sub panel does not count as pointing at it.
        private static let dwell = Duration.milliseconds(120)
        var onEnter: (CGRect) -> Void = { _ in }
        private var wait: Task<Void, Never>?

        override func updateTrackingAreas() {
            super.updateTrackingAreas()
            trackingAreas.forEach(removeTrackingArea)
            addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
        }

        override func mouseEntered(with event: NSEvent) {
            wait?.cancel()
            wait = Task { [weak self] in
                do { try await Task.sleep(for: Self.dwell) } catch { return }
                guard let self, let window else { return }
                onEnter(window.convertToScreen(convert(bounds, to: nil)))
            }
        }

        override func mouseExited(with event: NSEvent) { wait?.cancel() }
    }
}

/// The sub panel, beside the main one.
@MainActor
final class SidePanel {
    private let panel: GlassPanel<SideContent>
    private var card = CGRect.zero
    private weak var main: NSWindow?

    init(model: MonitorModel, open: @escaping (URL) -> Void) {
        panel = GlassPanel(SideContent(model: model, open: open))
    }

    func contains(_ window: NSWindow?) -> Bool { panel.window === window }

    func show(beside main: NSWindow, card: CGRect) {
        self.main = main
        self.card = card
        fit()
        panel.show()
    }

    /// Follows the content, which grows as processes come in.
    func fit() {
        guard let main, let screen = (main.screen ?? .main)?.visibleFrame else { return }
        panel.fit { PanelPlace.side(height: $0, width: MonitorPanel.width, card: card, panel: main.frame, screen: screen) }
    }

    func close() {
        main = nil
        panel.close()
    }
}

struct SideContent: View {
    let model: MonitorModel
    let open: (URL) -> Void

    var body: some View {
        if let section = model.section, let reading = model.reading {
            DetailPanel(section: section, reading: reading, history: model.history, details: model.details,
                        isRestOpen: model.isRestOpen, onRest: model.toggleRest, open: open)
        }
    }
}
