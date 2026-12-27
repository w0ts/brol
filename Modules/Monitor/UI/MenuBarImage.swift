import AppKit

/// CPU and GPU bars and the memory gauge, for the menu bar. Rounded to half points, so that equal values mean an equal
/// picture: every new image makes the menu bar draw again.
struct MenuBarImage: Equatable {
    private static let bar = NSSize(width: 7, height: 16)
    private static let gap: CGFloat = 4
    private static let gauge: CGFloat = 16
    private static let gaugeLine: CGFloat = 3.5
    private static let gaugeGap: CGFloat = 6
    /// Finer steps do not show on a ring this small.
    private static let gaugeSteps = 60.0

    private let bars: [Int]
    /// Where app, wired and compressed memory end on the gauge.
    private let memoryEnds: [Int]

    init(_ reading: Reading?) {
        bars = [reading.map { $0.cpu.user + $0.cpu.system } ?? 0, reading?.gpu.load ?? 0]
            .map { Self.steps($0, of: Self.bar.height) }
        let memory = reading?.memory
        let app = memory?.app ?? 0, wired = memory?.wired ?? 0
        memoryEnds = [app, app + wired, memory?.used ?? 0].map { Int((min(1, max(0, $0)) * Self.gaugeSteps).rounded()) }
    }

    /// Off by a step at most, half a point: not worth drawing the menu bar again, which was most of Brol's work with a
    /// closed panel (2026-12-27).
    func looksLike(_ other: MenuBarImage) -> Bool {
        zip(bars + memoryEnds, other.bars + other.memoryEnds).allSatisfy { abs($0 - $1) <= 1 }
    }

    private static func steps(_ part: Double, of length: CGFloat) -> Int { Int((min(1, max(0, part)) * length * 2).rounded()) }

    /// Not bound to the main actor: AppKit may draw the image on any thread.
    func image() -> NSImage {
        let gaugeX = 2 * Self.bar.width + Self.gap + Self.gaugeGap
        return NSImage(size: NSSize(width: gaugeX + Self.gauge, height: Self.bar.height), flipped: false) { _ in
            for (index, step) in bars.enumerated() {
                drawBar(step, x: CGFloat(index) * (Self.bar.width + Self.gap), color: index == 0 ? NSColor(Tint.blue) : NSColor(Tint.pink))
            }
            drawGauge(x: gaugeX)
            return true
        }
    }

    private func drawBar(_ step: Int, x: CGFloat, color: NSColor) {
        let frame = NSRect(origin: NSPoint(x: x, y: 0), size: Self.bar)
        let shape = NSBezierPath(roundedRect: frame, xRadius: 2, yRadius: 2)
        NSColor.labelColor.withAlphaComponent(0.25).setFill()
        shape.fill()
        NSGraphicsContext.saveGraphicsState()
        shape.addClip()
        color.setFill()
        NSRect(x: x, y: 0, width: Self.bar.width, height: CGFloat(step) / 2).fill()
        NSGraphicsContext.restoreGraphicsState()
    }

    /// Clockwise from the top, as in the panel.
    private func drawGauge(x: CGFloat) {
        let centre = NSPoint(x: x + Self.gauge / 2, y: Self.bar.height / 2)
        func arc(from start: Int, to end: Int, _ color: NSColor) {
            guard end > start else { return }
            let path = NSBezierPath()
            path.appendArc(withCenter: centre, radius: (Self.gauge - Self.gaugeLine) / 2, startAngle: 90 - 360 * Double(start) / Self.gaugeSteps,
                           endAngle: 90 - 360 * Double(end) / Self.gaugeSteps, clockwise: true)
            path.lineWidth = Self.gaugeLine
            color.setStroke()
            path.stroke()
        }
        arc(from: memoryEnds.last ?? 0, to: Int(Self.gaugeSteps), .labelColor.withAlphaComponent(0.25))
        for (index, tint) in [Tint.blue, Tint.pink, Tint.amber].enumerated() {
            arc(from: index == 0 ? 0 : memoryEnds[index - 1], to: memoryEnds[index], NSColor(tint))
        }
    }
}
