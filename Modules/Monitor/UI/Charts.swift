import SwiftUI

enum Tint {
    static let blue = Color(red: 0.04, green: 0.45, blue: 1)
    static let pink = Color(red: 0.96, green: 0.29, blue: 0.60)
    static let amber = Color(red: 0.85, green: 0.60, blue: 0)
    static let green = Color(red: 0.12, green: 0.62, blue: 0.33)
    static let teal = Color(red: 0.06, green: 0.62, blue: 0.56)
    static let purple = Color(red: 0.51, green: 0.31, blue: 0.87)
    /// Dark enough for numbers on a light panel, light enough on a dark one.
    static let orange = Color(red: 0.85, green: 0.42, blue: 0)
    static let red = Color(red: 0.88, green: 0.16, blue: 0.18)
    static let gray = Color(white: 0.56)
    static let track = Color.primary.opacity(0.2)

    /// Through green and amber: blue mixed with orange is a gray.
    private static let heats: [(heat: Double, color: Color)] = [(0, blue), (0.15, teal), (0.3, green), (0.4, amber), (0.5, orange), (1, red)]

    /// `heat` from 0, cool, to 1, hot.
    static func heat(_ heat: Double) -> Color {
        guard let next = heats.firstIndex(where: { $0.heat >= heat }) else { return red }
        guard next > 0 else { return blue }
        let (low, high) = (heats[next - 1], heats[next])
        return low.color.mix(with: high.color, by: (heat - low.heat) / (high.heat - low.heat))
    }
}

/// A ring filled clockwise from the top, by one or more parts that follow each other.
struct Ring: View {
    struct Part {
        let value: Double
        let color: Color
    }

    let parts: [Part]
    let thickness: CGFloat

    init(_ value: Double?, color: Color = Tint.blue, thickness: CGFloat) {
        self.init(parts: [Part(value: value ?? 0, color: color)], thickness: thickness)
    }

    init(parts: [Part], thickness: CGFloat) {
        self.parts = parts
        self.thickness = thickness
    }

    var body: some View {
        ZStack {
            Circle().strokeBorder(Tint.track, lineWidth: thickness)
            ForEach(parts.indices, id: \.self) { index in
                let start = parts[..<index].reduce(0) { $0 + $1.value }
                Circle()
                    .inset(by: thickness / 2)
                    .trim(from: min(1, start), to: min(1, start + max(0, parts[index].value)))
                    .stroke(parts[index].color, lineWidth: thickness)
                    .rotationEffect(.degrees(-90))
            }
        }
    }
}

/// Stacked columns from 0 to 1, the newest at the right edge.
struct LoadGraph: View {
    let values: [(user: Double, system: Double)]

    var body: some View {
        Canvas { context, size in
            let columns = Columns(count: values.count, width: size.width)
            for (index, value) in values.enumerated() {
                let user = size.height * min(1, value.user)
                let system = min(size.height - user, size.height * value.system)
                let x = columns.x(index)
                context.fill(Path(CGRect(x: x, y: size.height - user, width: columns.width, height: user)), with: .color(Tint.blue))
                context.fill(Path(CGRect(x: x, y: size.height - user - system, width: columns.width, height: system)), with: .color(Tint.pink))
            }
        }
    }
}

/// Two flows around a middle line, both on the same scale: `up` above it, `down` below.
struct FlowGraph: View {
    let values: [Reading.Rates]

    var body: some View {
        Canvas { context, size in
            let peak = max(1, values.flatMap { [$0.up, $0.down] }.max() ?? 1)
            let middle = size.height / 2
            let columns = Columns(count: values.count, width: size.width)
            for (index, value) in values.enumerated() {
                let up = max(0.5, middle * value.up / peak)
                let down = max(0.5, middle * value.down / peak)
                let x = columns.x(index)
                context.fill(Path(CGRect(x: x, y: middle - up, width: columns.width, height: up)), with: .color(Tint.pink))
                context.fill(Path(CGRect(x: x, y: middle, width: columns.width, height: down)), with: .color(Tint.blue))
            }
        }
    }
}

private struct Columns {
    let step: CGFloat
    let offset: Int
    var width: CGFloat { step * 0.68 }

    init(count: Int, width: CGFloat) {
        step = width / CGFloat(History.length)
        offset = max(0, History.length - count)
    }

    func x(_ index: Int) -> CGFloat { CGFloat(index + offset) * step }
}
