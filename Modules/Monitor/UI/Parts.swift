import Foundation
import SwiftUI

/// How values read in the panel.
enum Wording {
    static func percent(_ value: Double?) -> String? { value.map { "\(Int(($0 * 100).rounded()))%" } }
    static func percent(_ value: Double, digits: Int) -> String {
        (value * 100).formatted(.number.precision(.fractionLength(digits))) + "%"
    }

    static func bytes(_ value: Double) -> String { Int64(value).formatted(.byteCount(style: .memory, spellsOutZero: false)) }
    static func watts(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(1))) + " W" }

    /// The two largest units.
    static func uptime(_ seconds: TimeInterval) -> String {
        let minutes = Int(seconds) / 60
        let parts = [(minutes / 1440, "day"), (minutes / 60 % 24, "hour"), (minutes % 60, "minute")].filter { $0.0 > 0 }
        return parts.isEmpty ? "Less than a minute" : parts.prefix(2).map { "\($0) \($1)\($0 == 1 ? "" : "s")" }.joined(separator: ", ")
    }

    static func degrees(_ value: Double?) -> String? { value.map { "\(Int($0.rounded()))°" } }
    static func gigahertz(_ value: Double?) -> String? {
        value.map { "\($0.formatted(.number.precision(.fractionLength(2)))) GHz" }
    }

    static func duration(minutes: Int) -> String {
        "\(minutes / 60):" + String(format: "%02d", minutes % 60)
    }

    /// Beside the battery in the menu bar: the time while it runs down or charges, else the level.
    static func batteryTitle(_ battery: Reading.Battery) -> String {
        battery.minutes.map(duration) ?? percent(battery.level) ?? ""
    }

    static func menuBar(_ reading: Reading) -> String {
        let parts = [("CPU", reading.cpu.user + reading.cpu.system), ("memory", reading.memory.used)]
            .compactMap { name, value in percent(value).map { "\(name) \($0)" } }
        return (parts + [reading.battery.map { "battery " + batteryDetail($0) }].compactMap { $0 }).joined(separator: ", ")
    }

    static func batteryDetail(_ battery: Reading.Battery) -> String {
        let time = battery.minutes.map { duration(minutes: $0) + (battery.state == .charging ? " until full" : " left") }
        return [percent(battery.level), battery.state.label, time].compactMap { $0 }.joined(separator: " · ")
    }

    static func rate(_ bytes: Double) -> String {
        "\(Int64(bytes).formatted(.byteCount(style: .file, spellsOutZero: false)))/s"
    }
}

struct Card<Content: View>: View {
    var isSelected = false
    @ViewBuilder let content: Content

    var body: some View {
        content
            .padding(.horizontal, 8)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity)
            .background(.background.opacity(0.55), in: .rect(cornerRadius: 9))
            .overlay(RoundedRectangle(cornerRadius: 9)
                .strokeBorder(isSelected ? AnyShapeStyle(Tint.blue) : AnyShapeStyle(.primary.opacity(0.1)), lineWidth: isSelected ? 1.5 : 1))
    }
}

struct Header: View {
    let title: String
    let detail: String

    init(_ title: String, detail: String) {
        self.title = title
        self.detail = detail
    }

    var body: some View {
        HStack {
            Text(title).foregroundStyle(Tint.blue)
            Spacer()
            Text(detail)
        }
    }
}

struct Legend: View {
    let name: String
    let color: Color
    let value: String?

    init(_ name: String, _ color: Color, value: String? = nil) {
        self.name = name
        self.color = color
        self.value = value
    }

    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(name)
            if let value {
                Spacer()
                Text(value)
            }
        }
    }
}

/// A ring with its value inside.
struct Gauge: View {
    enum Size { case small, medium, large }

    private let parts: [Ring.Part]
    private let value: String?
    private let caption: String?
    private let title: String?
    private let size: Size

    init(_ fraction: Double?, _ value: String?, _ caption: String?, title: String? = nil, size: Size? = nil) {
        self.init(parts: [.init(value: fraction ?? 0, color: Tint.blue)], value, caption, title: title,
                  size: size ?? (title == nil ? .small : .medium))
    }

    init(parts: [Ring.Part], _ value: String?, _ caption: String?, title: String? = nil, size: Size) {
        self.parts = parts
        self.value = value
        self.caption = caption
        self.title = title
        self.size = size
    }

    var body: some View {
        ZStack {
            Ring(parts: parts, thickness: size == .large ? 7 : size == .medium ? 2.5 : 4)
            VStack(spacing: 0) {
                if let title { Text(title).font(.system(size: 10)) }
                Text(value ?? "–").font(.system(size: size == .large ? 23 : size == .medium ? 16 : 14))
                if let caption {
                    Text(caption).font(.system(size: size == .large ? 11 : 9))
                        .foregroundStyle(size == .large ? .primary : .secondary)
                }
            }
        }
        .frame(width: diameter, height: diameter)
    }

    private var diameter: CGFloat {
        switch size {
        case .small: 54
        case .medium: 72
        case .large: 96
        }
    }
}

/// Two rates and their graph.
struct FlowSection: View {
    let rates: Reading.Rates
    let names: (up: String, down: String)
    let history: [Reading.Rates]
    var showsPeaks = false

    var body: some View {
        VStack(spacing: 5) {
            HStack {
                rate(rates.up, names.up, Tint.pink)
                rate(rates.down, names.down, Tint.blue)
            }
            FlowGraph(values: history).frame(height: 58)
            if showsPeaks {
                HStack {
                    Text("\(names.up) \(peak(\.up))")
                    Spacer()
                    Text("\(names.down) \(peak(\.down))")
                }
                .font(.system(size: 11))
                .help("The highest in the graph")
            }
        }
    }

    private func peak(_ flow: KeyPath<Reading.Rates, Double>) -> String {
        Wording.rate(history.map { $0[keyPath: flow] }.max() ?? 0)
    }

    private func rate(_ value: Double, _ name: String, _ color: Color) -> some View {
        VStack(spacing: 1) {
            Text(Wording.rate(value)).font(.system(size: 17))
            Legend(name, color)
        }
        .frame(maxWidth: .infinity)
    }
}

/// Lit while something is read or written.
struct Activity: View {
    let rate: Double?
    let color: Color

    var body: some View {
        Circle().fill((rate ?? 0) > 0 ? color : Tint.track).frame(width: 8, height: 8)
    }
}
