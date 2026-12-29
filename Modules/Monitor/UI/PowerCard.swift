import SwiftUI

/// Where the power comes from, where it goes, and a line for each part (the User's pick of the designs, 2026-12-27).
struct PowerCard: View {
    private static let box = CGSize(width: 76, height: 38)
    /// With a line for the voltage.
    private static let sourceHeight: CGFloat = 51
    private static let gap: CGFloat = 8
    /// More boxes than this do not fit; the list has every port.
    private static let mostPorts = 4

    let power: PowerUse
    let supply: Details.Supply
    /// Of the list: what flows is known at once.
    let isMeasuring: Bool
    /// nil on a Mac without one.
    let battery: Reading.Battery?
    let isCPUOpen: Bool
    let onCPU: () -> Void

    private var ports: [Details.Port] {
        let most = power.ports.sorted { ($0.watts ?? 0) > ($1.watts ?? 0) }.prefix(Self.mostPorts)
        return power.ports.filter(most.contains)
    }

    var body: some View {
        Card {
            VStack(spacing: 0) {
                Header("POWER", detail: battery.map(state(of:)) ?? "").padding(.bottom, 5)
                sources
                if !ports.isEmpty { usb }
                SplitBar(parts: isMeasuring ? [.init(value: 1, color: Tint.track)] : bar).padding(.vertical, 7)
                list
            }
        }
    }

    /// The box of the battery shows how full it is; the level is only written when there is no box.
    private func state(of battery: Reading.Battery) -> String {
        [battery.state.label, power.battery == nil ? Wording.percent(battery.level) : nil].compactMap { $0 }.joined(separator: " · ")
    }

    // MARK: Flow

    private var sources: some View {
        HStack(spacing: 0) {
            FlowBox(name: supply.adapterRating.map { "\($0) W Adapter" } ?? "Adapter", value: power.adapter.map(Self.watts) ?? "None",
                    detail: supply.adapterVolts.map(Self.volts), color: Tint.green, isOff: power.adapter == nil)
                .frame(width: Self.box.width)
                .help(supply.adapterRating.map { "The adapter can give up to \($0) W." } ?? "")
            FlowLink(watts: power.adapter ?? 0, color: Tint.green) { [CGPoint(x: 0, y: $0.height / 2), CGPoint(x: $0.width, y: $0.height / 2)] }
            FlowBox(name: "This Mac", value: power.own.map(Self.watts) ?? "–", detail: supply.railVolts.map(Self.volts), color: Tint.blue)
                .frame(width: Self.box.width)
                .help("The voltage is that of the power bus rail.")
            if let flow = power.battery {
                let ends: (CGSize) -> [CGPoint] = { [CGPoint(x: 0, y: $0.height / 2), CGPoint(x: $0.width, y: $0.height / 2)] }
                let color = abs(flow) < PowerUse.least ? Tint.gray : flow > 0 ? Tint.green : Tint.amber
                FlowLink(watts: abs(flow), color: color) { flow > 0 ? ends($0) : ends($0).reversed() }
                FlowBox(name: "Battery", value: Self.watts(abs(flow)), detail: supply.batteryVolts.map(Self.volts), color: color,
                        isOff: abs(flow) < PowerUse.least, level: battery?.level)
                    .frame(width: Self.box.width)
                    .help(Wording.percent(battery?.level).map { "\($0) charged" } ?? "")
            }
        }
        .frame(height: Self.sourceHeight)
    }

    /// From under this Mac to a box for each port.
    private var usb: some View {
        GeometryReader { space in
            let width = space.size.width, count = CGFloat(ports.count)
            let box = ports.count == 1 ? Self.box.width : (width - Self.gap * (count - 1)) / count
            let centers = ports.indices.map { ports.count == 1 ? middle(of: width) : CGFloat($0) * (box + Self.gap) + box / 2 }
            ForEach(Array(zip(ports, centers)), id: \.0.id) { port, center in
                FlowLink(watts: port.watts ?? 0, color: Tint.purple) { size in
                    let start = middle(of: width), turn: CGFloat = 10
                    return abs(center - start) < 1 ? [CGPoint(x: start, y: 0), CGPoint(x: start, y: size.height)]
                        : [CGPoint(x: start, y: 0), CGPoint(x: start, y: turn), CGPoint(x: center, y: turn), CGPoint(x: center, y: size.height)]
                }
                .frame(height: 28)
                FlowBox(name: port.device ?? port.name, value: port.watts.map(Self.watts) ?? "–", color: Tint.purple)
                    .frame(width: box, height: Self.box.height)
                    .position(x: center, y: 28 + Self.box.height / 2)
                    .help("USB port \(port.name)")
            }
        }
        .frame(height: 28 + Self.box.height)
    }

    /// Of the box of this Mac, which is the last one without a battery.
    private func middle(of width: CGFloat) -> CGFloat { power.battery == nil ? width - Self.box.width / 2 : width / 2 }

    // MARK: List

    private var bar: [SplitBar.Part] {
        power.parts.map { .init(value: $0.watts, color: Self.color(of: $0.id)) }
            + power.ports.map { .init(value: $0.watts ?? 0, color: Tint.purple) } + [.init(value: power.rest ?? 0, color: Tint.gray)]
    }

    private static func color(of part: String) -> Color {
        switch part {
        case PowerUse.Name.cpu: Tint.blue
        case PowerUse.Name.graphics: Tint.pink
        case PowerUse.Name.memory: Tint.amber
        default: Tint.teal
        }
    }

    private var list: some View {
        VStack(spacing: 1) {
            ForEach(power.parts) { part in
                if part.id == PowerUse.Name.cpu { cpu(part) } else { line(part.id, Self.color(of: part.id), part.watts) }
            }
            ForEach(power.ports) { port in
                line("USB · \(port.device ?? port.name)", Tint.purple, port.watts).help("USB port \(port.name). macOS tells its power once a minute.")
            }
            if let rest = power.rest {
                line(PowerUse.Name.rest, Tint.gray, rest)
                    .help("What is left of the total: these have no sensor of their own. Also the keyboard, speakers and conversion losses.")
            }
        }
    }

    /// Unfolds into the parts of the chip.
    @ViewBuilder private func cpu(_ part: PowerUse.Part) -> some View {
        Button(action: onCPU) {
            HStack(spacing: 6) {
                swatch(Self.color(of: part.id))
                Text(part.id)
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .semibold)).foregroundStyle(.secondary)
                    .rotationEffect(.degrees(isCPUOpen ? 90 : 0))
                Spacer()
                Text(text(part.watts))
            }
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityValue("\(text(part.watts)), \(isCPUOpen ? "expanded" : "collapsed")")
        if isCPUOpen {
            ForEach(power.chip) { part in
                HStack {
                    Text(part.id).lineLimit(1)
                    Spacer()
                    Text(text(part.watts))
                }
                .foregroundStyle(.secondary)
                .padding(.leading, 14)
            }
        }
    }

    private func line(_ name: String, _ color: Color, _ watts: Double?) -> some View {
        HStack(spacing: 6) {
            swatch(color)
            Text(name).lineLimit(1)
            Spacer()
            Text(watts.map(text) ?? "–")
        }
    }

    private func swatch(_ color: Color) -> some View { color.frame(width: 8, height: 8).clipShape(.rect(cornerRadius: 2)) }

    private func text(_ watts: Double) -> String {
        isMeasuring ? "–" : Self.watts(watts)
    }

    private static func watts(_ value: Double) -> String { Wording.measure(.init(id: "", value: value, unit: .watts)) }
    private static func volts(_ value: Double) -> String { Wording.measure(.init(id: "", value: value, unit: .volts)) }
}

/// A bar divided by the parts' shares.
struct SplitBar: View {
    struct Part {
        let value: Double
        let color: Color
    }

    private static let gap: CGFloat = 2
    let parts: [Part]

    var body: some View {
        GeometryReader { space in
            let shown = parts.filter { $0.value > 0 }
            let total = shown.reduce(0) { $0 + $1.value }, room = max(0, space.size.width - Self.gap * CGFloat(max(0, shown.count - 1)))
            HStack(spacing: Self.gap) {
                ForEach(shown.indices, id: \.self) { index in
                    shown[index].color.frame(width: room * shown[index].value / total).clipShape(.rect(cornerRadius: 2))
                }
            }
        }
        .frame(height: 8)
        .accessibilityHidden(true)
    }
}

private struct FlowBox: View {
    let name: String
    let value: String
    var detail: String?
    let color: Color
    var isOff = false
    /// Fills the box from the left, as a bar.
    var level: Double?

    var body: some View {
        VStack(spacing: 0) {
            Text(value).font(.system(size: 13, weight: .semibold))
            Text(name).font(.system(size: 10)).foregroundStyle(.secondary).lineLimit(1).minimumScaleFactor(0.8)
            if let detail { Text(detail).font(.system(size: 10)).foregroundStyle(.secondary) }
        }
        .padding(.horizontal, 4)
        .opacity(isOff ? 0.5 : 1)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(alignment: .leading) {
            if let level {
                GeometryReader { space in color.opacity(0.25).frame(width: space.size.width * min(1, max(0, level))) }
                    .clipShape(.rect(cornerRadius: 7))
            }
        }
        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(isOff ? Tint.track : color, lineWidth: 1.5))
        .accessibilityElement(children: .combine)
        .accessibilityValue(Wording.percent(level) ?? "")
    }
}
