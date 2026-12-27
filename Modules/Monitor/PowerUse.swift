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
        static let efficiency = "Efficiency Cores", performance = "Performance Cores"
        static let cores = "Cores",chipRest = "Rest of the Chip", rest = "SSD, Wi-Fi, Fans and More"
    }

    /// How many looks a second apart to average: the sensors do not change at the same moment, and the load jumps.
    static let looks = 10
    /// Less than this flows nowhere.
    static let least = 0.05

    /// Of the Mac itself, without what it cannot tell apart. The CPU is the sum of `chip`.
    var parts: [Part]
    /// The USB ports with a device, or that give power.
    var ports: [Details.Port]
    /// What the CPU's line unfolds into (the User, 2026-12-27). Empty when the CPU is not known.
    var chip: [Part]
    /// What the total has beyond the parts and the ports: these have no sensor. nil when the total or the CPU is not known.
    var rest: Double?
    /// With the ports, without what goes into the battery.
    var total: Double?
    /// nil without one.
    var adapter: Double?
    /// Into the battery when positive, out of it when negative; nil without a battery.
    var battery: Double?

    /// The Mac without its ports.
    var own: Double? { total.map { max(0, $0 - ports.reduce(0) { $0 + ($1.watts ?? 0) }) } }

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
        chip = mean(Name.cpu).flatMap { $0 > 0 ? $0 : nil }.map { cores in
            let types = [Name.efficiency, Name.performance].compactMap { part($0, [$0]) }
            let others = [part(Name.neural, [Name.neural]), Self.chipRest(looks).map { Part(id: Name.chipRest, watts: max(0, $0)) }]
            return (types.count == 2 ? types : [Part(id: Name.cores, watts: cores)]) + others.compactMap { $0 }
        } ?? []
        let cpu = chip.isEmpty ? nil : Part(id: Name.cpu, watts: chip.reduce(0) { $0 + $1.watts })
        parts = [cpu, part(Name.graphics, [Name.graphics]), part(Name.memory, [Name.memory, Name.controller]), part(Name.display, [Name.display])]
            .compactMap { $0 }
        self.ports = ports.filter { $0.device != nil || ($0.watts ?? 0) > 0 }
        adapter = mean(Name.adapter).flatMap { $0 > Self.least ? $0 : nil }
        battery = mean(Name.battery)
        // The controller's own total is the same, a second late (measured with and without an adapter).
        total = if let battery, mean(Name.adapter) != nil { max(0, (adapter ?? 0) - battery) } else { mean(Name.total) }
        rest = nil
        if let own, cpu != nil { rest = max(0, own - parts.reduce(0) { $0 + $1.watts }) }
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

    /// `groups`: one number per group of cores, the efficiency cores first. Empty when they are not told apart.
    static func byCoreType(_ groups: [Double]) -> [String: Double] {
        guard groups.count > 1 else { return [:] }
        return [Name.efficiency: groups[0], Name.performance: groups.dropFirst().reduce(0, +)]
    }

    /// The whole chip's power comes a second after the counters': it belongs to the look before.
    static func adding(_ look: [String: Double], to looks: [[String: Double]]) -> [[String: Double]] {
        var now = look
        let late = now.removeValue(forKey: Name.chip)
        let before = looks.last.map { last in late.map { last.merging([Name.chip: $0]) { $1 } } ?? last }
        return (looks.dropLast() + [before].compactMap { $0 } + [now]).suffix(Self.looks)
    }

    /// As high as the real one, to keep its place while it is measured. What flows is real: `sensors` tell it at the first look.
    static func placeholder(sensors: [String: Double], ports: [Details.Port]) -> PowerUse {
        let names = [Name.cpu, Name.efficiency, Name.performance, Name.graphics, Name.memory, Name.neural, Name.display, Name.chip]
        return PowerUse(looks: [Dictionary(uniqueKeysWithValues: names.map { ($0, 1.0) }).merging(sensors) { $1 }], ports: ports)
    }
}
