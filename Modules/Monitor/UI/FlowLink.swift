import AppKit
import SwiftUI

/// An arrow with dots that run the way the power flows; thicker for more power, and only dashes for none.
struct FlowLink: View {
    let watts: Double
    let color: Color
    /// From where the power comes to where it goes.
    let points: (CGSize) -> [CGPoint]

    var body: some View {
        GeometryReader { space in
            let route = FlowRoute(points: points(space.size))
            if watts < PowerUse.least {
                route.line.stroke(Tint.track, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
            } else {
                route.shaft.stroke(color, lineWidth: FlowRoute.thickness(of: watts))
                route.tip.fill(color)
                FlowDots(path: route.shaft.cgPath)
            }
        }
        .accessibilityHidden(true)
    }
}

struct FlowRoute {
    static let tipLength: CGFloat = 8
    private static let tipWidth: CGFloat = 13, radius: CGFloat = 6
    let points: [CGPoint]

    static func thickness(of watts: Double) -> CGFloat { 4 + min(5, watts / 12) }

    /// The whole way.
    var line: Path { Self.path(points) }

    /// Up to the arrow's tip.
    var shaft: Path {
        guard let end = points.last, let way = direction else { return Path() }
        return Self.path(points.dropLast() + [CGPoint(x: end.x - way.dx * (Self.tipLength - 1), y: end.y - way.dy * (Self.tipLength - 1))])
    }

    var tip: Path {
        guard let end = points.last, let way = direction else { return Path() }
        let base = CGPoint(x: end.x - way.dx * Self.tipLength, y: end.y - way.dy * Self.tipLength), half = Self.tipWidth / 2
        var path = Path()
        path.addLines([end, CGPoint(x: base.x - way.dy * half, y: base.y + way.dx * half), CGPoint(x: base.x + way.dy * half, y: base.y - way.dx * half)])
        path.closeSubpath()
        return path
    }

    /// Of the last part, one long.
    private var direction: CGVector? {
        guard points.count > 1, let end = points.last else { return nil }
        let from = points[points.count - 2], length = hypot(end.x - from.x, end.y - from.y)
        return length > 0 ? CGVector(dx: (end.x - from.x) / length, dy: (end.y - from.y) / length) : nil
    }

    private static func path(_ points: [CGPoint]) -> Path {
        guard let first = points.first, let last = points.last else { return Path() }
        var path = Path()
        path.move(to: first)
        for (corner, next) in zip(points.dropFirst(), points.dropFirst(2)) { path.addArc(tangent1End: corner, tangent2End: next, radius: radius) }
        path.addLine(to: last)
        return path
    }
}

/// Moved by macOS's own compositor, not by Brol, and only while the panel is on the screen.
private struct FlowDots: NSViewRepresentable {
    let path: CGPath

    func makeNSView(context: Context) -> DotsView { DotsView() }
    func updateNSView(_ view: DotsView, context: Context) { view.path = path }

    final class DotsView: NSView {
        private static let spacing = 10.0, secondsPerDot = 0.8, key = "flow"
        private let dots = CAShapeLayer()

        var path: CGPath? {
            didSet { if path != oldValue { dots.path = path } }
        }

        init() {
            super.init(frame: .zero)
            wantsLayer = true
            dots.fillColor = nil
            dots.strokeColor = .white
            dots.lineWidth = 2.6
            dots.lineCap = .round
            dots.lineDashPattern = [0.01, NSNumber(value: Self.spacing - 0.01)]
            layer?.addSublayer(dots)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        /// As SwiftUI's paths: from the top.
        override var isFlipped: Bool { true }
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            dots.removeAnimation(forKey: Self.key)
            guard window != nil, !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
            let run = CABasicAnimation(keyPath: "lineDashPhase")
            run.fromValue = 0
            run.toValue = -Self.spacing
            run.duration = Self.secondsPerDot
            run.repeatCount = .infinity
            // Enough for dots this slow.
            run.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            run.isRemovedOnCompletion = false
            dots.add(run, forKey: Self.key)
        }
    }
}
