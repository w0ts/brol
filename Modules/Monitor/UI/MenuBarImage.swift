import AppKit

/// What the menu bar shows: CPU and GPU bars, the memory gauge, and the battery. Rounded to half points, so that
/// equal values mean an equal picture: every new image makes the menu bar draw again.
struct MenuBarImage: Equatable {
    private static let bar = NSSize(width: 7, height: 16)
    private static let cell = NSSize(width: 23, height: 12)
    private static let gap: CGFloat = 4
    private static let gauge: CGFloat = 16
    private static let gaugeLine: CGFloat = 3.5
    private static let gaugeGap: CGFloat = 6
    /// Finer steps do not show on a ring this small.
    private static let gaugeSteps = 60.0
    private static let batteryGap: CGFloat = 8
    private static let lowBattery = 0.2
    private static let edge: CGFloat = 1.2

    private let bars: [Int]
    /// Where app, wired and compressed memory end on the gauge.
    private let memoryEnds: [Int]
    private let charge: Int?
    private let state: Reading.Battery.State?
    private let isLow: Bool

    init(_ reading: Reading?) {
        bars = [reading.map { $0.cpu.user + $0.cpu.system } ?? 0, reading?.gpu.load ?? 0]
            .map { Self.steps($0, of: Self.bar.height) }
        let memory = reading?.memory
        let app = memory?.app ?? 0, wired = memory?.wired ?? 0
        memoryEnds = [app, app + wired, memory?.used ?? 0].map { Int((min(1, max(0, $0)) * Self.gaugeSteps).rounded()) }
        charge = reading?.battery.map { Self.steps($0.level, of: Self.cell.width - 4) }
        state = reading?.battery?.state
        isLow = reading?.battery.map { $0.state == .onBattery && $0.level <= Self.lowBattery } ?? false
    }

    private static func steps(_ part: Double, of length: CGFloat) -> Int { Int((min(1, max(0, part)) * length * 2).rounded()) }

    /// Not bound to the main actor: AppKit may draw the image on any thread.
    func image() -> NSImage {
        let gaugeX = 2 * Self.bar.width + Self.gap + Self.gaugeGap
        let gaugesWidth = gaugeX + Self.gauge
        let width = gaugesWidth + (charge == nil ? 0 : Self.batteryGap + Self.cell.width + 2)
        return NSImage(size: NSSize(width: width, height: Self.bar.height), flipped: false) { _ in
            for (index, step) in bars.enumerated() {
                drawBar(step, x: CGFloat(index) * (Self.bar.width + Self.gap), color: index == 0 ? NSColor(Tint.blue) : NSColor(Tint.pink))
            }
            drawGauge(x: gaugeX)
            if let charge { drawBattery(charge, x: gaugesWidth + Self.batteryGap) }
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

    private func drawBattery(_ step: Int, x: CGFloat) {
        let frame = NSRect(x: x, y: (Self.bar.height - Self.cell.height) / 2, width: Self.cell.width, height: Self.cell.height)
        let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        NSColor.labelColor.withAlphaComponent(0.6).set()
        outline.stroke()
        NSBezierPath(roundedRect: NSRect(x: frame.maxX + 0.5, y: frame.midY - 2, width: 1.5, height: 4), xRadius: 0.7, yRadius: 0.7).fill()
        (isLow ? NSColor.systemRed : state == .charging ? .systemGreen : .labelColor).setFill()
        let inside = frame.insetBy(dx: 2, dy: 2)
        NSBezierPath(roundedRect: NSRect(x: inside.minX, y: inside.minY, width: CGFloat(step) / 2, height: inside.height), xRadius: 1.5, yRadius: 1.5).fill()
        if let symbol = state?.symbol { drawSymbol(symbol, in: frame) }
    }

    /// With a clear edge around it, so that it shows on any level.
    private func drawSymbol(_ name: String, in frame: NSRect) {
        let look = NSImage.SymbolConfiguration(pointSize: 10, weight: .bold).applying(.init(paletteColors: [.labelColor]))
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(look) else { return }
        let place = NSRect(x: frame.midX - symbol.size.width / 2, y: frame.midY - symbol.size.height / 2,
                           width: symbol.size.width, height: symbol.size.height)
        for angle in stride(from: 0, to: 2 * Double.pi, by: .pi / 4) {
            symbol.draw(in: place.offsetBy(dx: Self.edge * cos(angle), dy: Self.edge * sin(angle)),
                        from: .zero, operation: .destinationOut, fraction: 1)
        }
        symbol.draw(in: place, from: .zero, operation: .sourceOver, fraction: 1)
    }
}

private extension Reading.Battery.State {
    var symbol: String? {
        switch self {
        case .charging: "bolt.fill"
        case .notCharging: "powerplug.fill"
        case .onBattery: nil
        }
    }
}
