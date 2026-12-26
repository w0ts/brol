import AppKit

/// The battery for the menu bar. Rounded to half points, as MenuBarImage.
struct BatteryImage: Equatable {
    private static let height: CGFloat = 16
    private static let cell = NSSize(width: 23, height: 12)
    private static let low = 0.2
    private static let edge: CGFloat = 1.2

    private let charge: Int
    private let state: Reading.Battery.State
    private let isLow: Bool

    init(_ battery: Reading.Battery) {
        charge = Int((min(1, max(0, battery.level)) * (Self.cell.width - 4) * 2).rounded())
        state = battery.state
        isLow = battery.state == .onBattery && battery.level <= Self.low
    }

    /// Not bound to the main actor: AppKit may draw the image on any thread.
    func image() -> NSImage {
        NSImage(size: NSSize(width: Self.cell.width + 2, height: Self.height), flipped: false) { _ in
            draw()
            return true
        }
    }

    private func draw() {
        let frame = NSRect(x: 0, y: (Self.height - Self.cell.height) / 2, width: Self.cell.width, height: Self.cell.height)
        let outline = NSBezierPath(roundedRect: frame.insetBy(dx: 0.5, dy: 0.5), xRadius: 3, yRadius: 3)
        NSColor.labelColor.withAlphaComponent(0.6).set()
        outline.stroke()
        NSBezierPath(roundedRect: NSRect(x: frame.maxX + 0.5, y: frame.midY - 2, width: 1.5, height: 4), xRadius: 0.7, yRadius: 0.7).fill()
        (isLow ? NSColor.systemRed : state == .charging ? .systemGreen : .labelColor).setFill()
        let inside = frame.insetBy(dx: 2, dy: 2)
        NSBezierPath(roundedRect: NSRect(x: inside.minX, y: inside.minY, width: CGFloat(charge) / 2, height: inside.height), xRadius: 1.5, yRadius: 1.5).fill()
        if let symbol = state.symbol { drawSymbol(symbol, in: frame) }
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
