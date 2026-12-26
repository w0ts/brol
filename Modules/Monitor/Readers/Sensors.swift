/// The temperatures, power, currents and voltages of the sensors sub panel. Apple does not document the sensors: their
/// names are from Stats (Monitor-NOTICE.txt); those this Mac does not have are left out.
final class Sensors {
    private static let places = [
        ("Airflow Left", "TaLP"), ("Airflow Right", "TaRF"), ("Palm Rest 1", "Ts0P"), ("Palm Rest 2", "Ts1P"), ("SSD", "TH0x"),
        ("Thunderbolt Left", "TaLT"), ("Thunderbolt Right", "TaRT"), ("Wi-Fi", "TW0P"),
    ]
    private static let power = [(Power.display, "PDBR"), (Power.adapter, "PDTR"), (Power.total, "PSTR")]
    private static let graphics = ["Tg1U", "Tg1k", "Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]

    private let smc: SMC
    private let energy = EnergyReport()
    private let parts: [(name: String, keys: [String])]
    /// A sleeping core gives no temperature; its last one stays.
    private var known: [String: Double] = [:]
    private var powerLooks: [[String: Double]] = []

    init(smc: SMC, performanceCores: Int) {
        self.smc = smc
        // Tex and Tpx repeat the highest of the others.
        let efficiency = smc.keys(from: "Te").filter { !$0.hasPrefix("Tex") }
        let performance = smc.keys(from: "Tp").filter { !$0.hasPrefix("Tpx") }
        let cores = CoreSensors.byCore(performance, cores: performanceCores)
        let graphics = Self.graphics.filter { smc.value($0) != nil }
        parts = [("Battery", smc.keys(from: "TB"))]
            // Three sensors per point; which cores are at which point is not known.
            + (efficiency.count == 6 ? [("CPU Efficiency Cores A", Array(efficiency[..<3])), ("CPU Efficiency Cores B", Array(efficiency[3...]))]
                : [("CPU Efficiency Cores", efficiency)])
            + (cores.map { $0.enumerated().map { ("CPU Performance Core \($0.offset + 1)", $0.element) } } ?? [("CPU Performance Cores", performance)])
            + (graphics.isEmpty ? [("Graphics", smc.keys(from: "Tg"))] : graphics.enumerated().map { ("Graphics \($0.offset + 1)", [$0.element]) })
            + Self.places.map { ($0.0, [$0.1]) }
    }

    func forget() { (known, powerLooks) = ([:], []) }

    /// Notes the temperatures of the cores that are awake, and what everything used since the last look.
    func look() {
        _ = temperatures()
        let sensors = Self.power.compactMap { name, key in smc.value(key).map { (name, $0) } }
        let now = (energy?.read() ?? [:]).merging(sensors) { chip, _ in chip }
        powerLooks = (powerLooks + [now]).suffix(Power.looks)
    }

    func temperatures() -> [Details.Temperature] {
        parts.compactMap { name, keys in
            let values = keys.compactMap(smc.value)
            guard !values.isEmpty else { return nil }
            if let now = Temperatures.mean(values) { known[name] = now }
            return .init(id: name, celsius: known[name])
        }
    }

    func power(battery: Double?) -> [Details.Measure] {
        (Power.list(powerLooks) + [battery.map { ("Battery", $0) }].compactMap { $0 })
            .map { .init(id: $0.0, value: $0.1, unit: .watts) }
    }

    func currents(battery: Double?) -> [Details.Measure] {
        [battery.map { .init(id: "Battery", value: $0, unit: .amperes) }].compactMap { $0 }
    }

    func voltages(battery: Double?) -> [Details.Measure] {
        [battery.map { .init(id: "Battery", value: $0, unit: .volts) }].compactMap { $0 }
            + measures([("Power Bus Rail", "VP0R")], .volts)
    }

    private func measures(_ wanted: [(name: String, key: String)], _ unit: Details.Measure.Unit) -> [Details.Measure] {
        wanted.compactMap { name, key in smc.value(key).map { .init(id: name, value: $0, unit: unit) } }
    }
}
