/// Where the power comes from and where it goes, in watts, over the last few looks.
struct PowerUse: Equatable, Sendable {
    struct Part: Equatable, Sendable, Identifiable {
        let id: String
        let watts: Double
    }

    /// By the names of the looks.
    enum Name {
        static let cpu = "CPU", graphics = "Graphics", memory = "Memory", controller = "Memory Controller", neural = "Neural Engine"
        static let display = "Display", chip = "Whole Chip", total = "Total Power", adapter = "Power Adapter", battery = "Battery"
        static let rest = "Everything Else", chipRest = "Rest of the Chip", unmeasured = "SSD, Wi-Fi, Fans and More"
    }

    /// How many looks a second apart to average: the sensors do not change at the same moment, and the load jumps.
    static let looks = 10
    /// Less than this flows nowhere.
    static let least = 0.05

    /// Of the Mac itself, without what it cannot tell apart.
    var parts: [Part]
    /// The USB ports that give power.
    var ports: [Details.Port]
    /// What the total has beyond the parts and the ports. Empty when the total or the CPU is not known.
    var rest: [Part]
    /// With the ports, without what goes into the battery.
    var total: Double?
    /// nil without one.
    var adapter: Double?
    /// Into the battery when positive, out of it when negative; nil without a battery.
    var battery: Double?

    /// The Mac without its ports.
    var own: Double? { total.map { max(0, $0 - ports.reduce(0) { $0 + ($1.watts ?? 0) }) } }
    var restWatts: Double { rest.reduce(0) { $0 + $1.watts } }

    init(looks: [[String: Double]], ports: [Details.Port]) {
        func mean(_ name: String) -> Double? {
            let values = looks.compactMap { $0[name] }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        func part(_ id: String, _ names: [String]) -> Part? {
            let values = names.compactMap(mean)
            return values.isEmpty ? nil : Part(id: id, watts: values.reduce(0, +))
        }
        // A CPU that uses nothing is a counter that does not count.
        let cpu = part(Name.cpu, [Name.cpu]).flatMap { $0.watts > 0 ? $0 : nil }
        let onChip = [cpu, part(Name.graphics, [Name.graphics]), part(Name.memory, [Name.memory, Name.controller])].compactMap { $0 }
        parts = onChip + [part(Name.display, [Name.display])].compactMap { $0 }
        self.ports = ports.filter { ($0.watts ?? 0) > 0 }
        adapter = mean(Name.adapter).flatMap { $0 > Self.least ? $0 : nil }
        battery = mean(Name.battery)
        // The controller's own total comes a second late, and holds what goes into the battery.
        total = if let battery, mean(Name.adapter) != nil { max(0, (adapter ?? 0) - battery) } else { mean(Name.total) }
        rest = []
        guard let own, cpu != nil else { return }
        var left = max(0, own - parts.reduce(0) { $0 + $1.watts })
        func take(_ watts: Double) -> Double {
            let taken = min(left, max(0, watts))
            left -= taken
            return taken
        }
        let neural = mean(Name.neural).map { Part(id: Name.neural, watts: take($0)) }
        let chip = Self.chipRest(looks).map { Part(id: Name.chipRest, watts: take($0)) }
        rest = [neural, chip].compactMap { $0 } + [Part(id: Name.unmeasured, watts: left)]
    }

    /// What the chip uses beyond its counters. Look by look: the newest one does not have the whole chip yet.
    private static func chipRest(_ looks: [[String: Double]]) -> Double? {
        let counters = [Name.cpu, Name.graphics, Name.memory, Name.controller, Name.neural]
        let known = looks.filter { $0[Name.chip] != nil }
        let whole = known.filter { $0[Name.cpu] != nil }
        guard !known.isEmpty else { return nil }
        let differences = whole.map { look in (look[Name.chip] ?? 0) - counters.reduce(0) { $0 + (look[$1] ?? 0) } }
        return differences.isEmpty ? 0 : differences.reduce(0, +) / Double(differences.count)
    }

    /// The whole chip's power comes a second after the counters': it belongs to the look before.
    static func adding(_ look: [String: Double], to looks: [[String: Double]]) -> [[String: Double]] {
        var now = look
        let late = now.removeValue(forKey: Name.chip)
        let before = looks.last.map { last in late.map { last.merging([Name.chip: $0]) { $1 } } ?? last }
        return (looks.dropLast() + [before].compactMap { $0 } + [now]).suffix(Self.looks)
    }

    /// As high as the real one, to keep its place while it is measured.
    static func placeholder(ports: [Details.Port]) -> PowerUse {
        let names = [Name.cpu, Name.graphics, Name.memory, Name.neural, Name.display, Name.chip, Name.adapter, Name.battery]
        return PowerUse(looks: [Dictionary(uniqueKeysWithValues: names.map { ($0, 1.0) })], ports: ports)
    }
}
