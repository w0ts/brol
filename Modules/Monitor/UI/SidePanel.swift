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

enum SidePlace {
    static let gap: CGFloat = 6

    /// Left of the main panel, or right of it when there is no room; level with the card, but whole on the screen.
    static func frame(size: CGSize, card: CGRect, panel: CGRect, screen: CGRect) -> CGRect {
        let left = panel.minX - gap - size.width
        let x = left >= screen.minX ? left : min(panel.maxX + gap, screen.maxX - size.width)
        let y = max(screen.minY, min(card.maxY, screen.maxY) - size.height)
        return CGRect(origin: CGPoint(x: x, y: y), size: size)
    }
}

/// The window of the sub panel. It never takes the keyboard.
@MainActor
final class SidePanel {
    private static let radius: CGFloat = 12
    private let window: NSPanel
    private let host: FirstClickView<SideContent>
    private var card = CGRect.zero
    private weak var main: NSWindow?

    init(model: MonitorModel, open: @escaping (URL) -> Void) {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        host = FirstClickView(rootView: SideContent(model: model, open: open))
        window.isReleasedWhenClosed = false
        window.level = .popUpMenu
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = Self.radius
        glass.layer?.masksToBounds = true
        host.translatesAutoresizingMaskIntoConstraints = false
        glass.addSubview(host)
        NSLayoutConstraint.activate([
            host.topAnchor.constraint(equalTo: glass.topAnchor), host.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
        ])
        window.contentView = glass
    }

    func contains(_ other: NSWindow?) -> Bool { other === window }

    func show(beside main: NSWindow, card: CGRect) {
        self.main = main
        self.card = card
        fit()
        window.orderFront(nil)
    }

    /// Follows the content, which grows as processes come in.
    func fit() {
        guard let main, let screen = (main.screen ?? .main)?.visibleFrame else { return }
        host.layoutSubtreeIfNeeded()
        let size = CGSize(width: MonitorPanel.width, height: min(host.fittingSize.height, screen.height))
        let frame = SidePlace.frame(size: size, card: card, panel: main.frame, screen: screen)
        if frame != window.frame { window.setFrame(frame, display: true) }
    }

    func close() {
        main = nil
        window.orderOut(nil)
    }
}

/// The panel never becomes key, and its buttons should not need a first click for that.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

struct SideContent: View {
    let model: MonitorModel
    let open: (URL) -> Void

    var body: some View {
        if let section = model.section, let reading = model.reading {
            DetailPanel(section: section, reading: reading, history: model.history, details: model.details, open: open)
        }
    }
}
