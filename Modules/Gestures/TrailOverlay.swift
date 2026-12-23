import AppKit

/// The pink trail: a click-through window over each screen, shown only while a gesture is drawn.
@MainActor
final class TrailOverlay {
    private static let lineWidth: CGFloat = 5

    private var windows: [(window: NSWindow, layer: CAShapeLayer)] = []
    private var path = CGMutablePath()

    /// `points` are in event coordinates: from the top left of the main screen.
    func begin(_ points: [GesturePoint]) {
        hide()
        guard let first = points.first, let top = NSScreen.screens.first?.frame.maxY else { return }
        path = CGMutablePath()
        path.move(to: Self.flipped(first, top: top))
        for point in points.dropFirst() { path.addLine(to: Self.flipped(point, top: top)) }
        windows = NSScreen.screens.map(Self.window)
        draw()
        for entry in windows { entry.window.orderFrontRegardless() }
    }

    func extend(to point: GesturePoint) {
        guard !windows.isEmpty, let top = NSScreen.screens.first?.frame.maxY else { return }
        path.addLine(to: Self.flipped(point, top: top))
        draw()
    }

    func hide() {
        for entry in windows { entry.window.orderOut(nil) }
        windows = []
    }

    private static func flipped(_ point: GesturePoint, top: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: top - point.y)
    }

    private func draw() {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for entry in windows {
            var toWindow = CGAffineTransform(translationX: -entry.window.frame.minX, y: -entry.window.frame.minY)
            entry.layer.path = path.copy(using: &toWindow)
        }
        CATransaction.commit()
    }

    private static func window(over screen: NSScreen) -> (window: NSWindow, layer: CAShapeLayer) {
        let window = NSWindow(contentRect: screen.frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = false
        window.ignoresMouseEvents = true
        window.level = .screenSaver
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.setFrame(screen.frame, display: false)
        let layer = CAShapeLayer()
        layer.strokeColor = NSColor.systemPink.cgColor
        layer.fillColor = nil
        layer.lineWidth = lineWidth
        layer.lineCap = .round
        layer.lineJoin = .round
        layer.contentsScale = screen.backingScaleFactor
        let view = NSView(frame: NSRect(origin: .zero, size: screen.frame.size))
        view.wantsLayer = true
        view.layer?.addSublayer(layer)
        window.contentView = view
        return (window, layer)
    }
}
