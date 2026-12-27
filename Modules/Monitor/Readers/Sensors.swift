/// The temperatures, power, currents and voltages of the sensors sub panel. Apple does not document the sensors: their
/// names are from Stats (Monitor-NOTICE.txt); those this Mac does not have are left out.
final class Sensors {
    private static let places = [
        ("Airflow", ["TaLP", "TaRF"]), ("Palm Rest", ["Ts0P", "Ts1P"]), ("SSD", ["TH0x"]), ("Thunderbolt", ["TaLT", "TaRT"]), ("Wi-Fi", ["TW0P"]),
    ]
    private static let power = [
        (PowerUse.Name.display, "PDBR"), (PowerUse.Name.adapter, "PDTR"), (PowerUse.Name.total, "PSTR"),
        // Linux calls it the heat pipe's power. Always more than CPU, graphics and memory together, measured on an M4 Max.
        (PowerUse.Name.chip, "PHPC"),
    ]
    private static let graphics = ["Tg1U", "Tg1k", "Tg0G", "Tg0H", "Tg0K", "Tg0L", "Tg0d", "Tg0e", "Tg0j", "Tg0k"]

    private let smc: SMC
    private let energy = EnergyReport()
    /// One line each: every core or place of a kind, with its sensors.
    private let groups: [(name: String, points: [[String]])]
    /// By a point's first sensor. A sleeping core gives no temperature; its last one stays.
    private var known: [String: Double] = [:]
    private var powerLooks: [[String: Double]] = []

    init(smc: SMC, performanceCores: Int) {
        self.smc = smc
        // Tex and Tpx repeat the highest of the others.
        let efficiency = smc.keys(from: "Te").filter { !$0.hasPrefix("Tex") }
        let performance = smc.keys(from: "Tp").filter { !$0.hasPrefix("Tpx") }
        let cores = CoreSensors.byCore(performance, cores: performanceCores)
        let graphics = Self.graphics.filter { smc.value($0) != nil }
        groups = [("Battery", [smc.keys(from: "TB")]),
                  // Three sensors per point; which cores are at which point is not known.
                  ("CPU Efficiency Cores", efficiency.count == 6 ? [Array(efficiency[..<3]), Array(efficiency[3...])] : [efficiency]),
                  ("CPU Performance Cores", cores ?? [performance]),
                  ("Graphics", graphics.isEmpty ? [smc.keys(from: "Tg")] : graphics.map { [$0] })]
            + Self.places.map { ($0.0, $0.1.map { [$0] }) }
    }

    func forget() { (known, powerLooks) = ([:], []) }

    /// Notes the temperatures of the cores that are awake, and what everything used since the last look.
    func look() {
        _ = temperatures()
        let sensors = Self.power.compactMap { name, key in smc.value(key).map { (name, $0) } }
            + [smc.batteryWatts.map { (PowerUse.Name.battery, $0) }].compactMap { $0 }
        let now = (energy?.read() ?? [:]).merging(sensors) { chip, _ in chip }
        powerLooks = PowerUse.adding(now, to: powerLooks)
    }

    func temperatures() -> [Details.Temperature] {
        groups.compactMap { name, points in
            let present = points.map { keys in (id: keys.first ?? "", values: keys.compactMap(smc.value)) }.filter { !$0.values.isEmpty }
            guard !present.isEmpty else { return nil }
            for point in present {
                if let now = Temperatures.mean(point.values) { known[point.id] = now }
            }
            return .init(id: name, celsius: present.compactMap { known[$0.id] })
        }
    }

    var isMeasuringPower: Bool { powerLooks.count < 2 }

    func power(ports: [Details.Port]) -> PowerUse {
        isMeasuringPower ? .placeholder(ports: ports) : PowerUse(looks: powerLooks, ports: ports)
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
