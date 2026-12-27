/// One look at the machine. Fractions go from 0 to 1. nil: this Mac did not give the value.
struct Reading: Equatable, Sendable {
    struct Core: Equatable, Sendable {
        enum Kind: Sendable { case efficiency, performance }
        let kind: Kind
        let load: Double
    }

    struct CPU: Equatable, Sendable {
        var user: Double
        var system: Double
        var cores: [Core]
        var efficiencyGigahertz: Double?
        var performanceGigahertz: Double?
        var gigahertz: Double? { performanceGigahertz ?? efficiencyGigahertz }
        var celsius: Double?
        /// Processes that wanted to run, over 1, 5 and 15 minutes.
        var loadAverages: [Double] = []

        func load(of kind: Core.Kind) -> Double? {
            let loads = cores.filter { $0.kind == kind }.map(\.load)
            return loads.isEmpty ? nil : loads.reduce(0, +) / Double(loads.count)
        }
    }

    struct GPU: Equatable, Sendable {
        var load: Double?
        /// In use, as a part of what the GPU has reserved.
        var memory: Double? {
            guard let usedBytes, let reservedBytes, reservedBytes > 0 else { return nil }
            return min(1, usedBytes / reservedBytes)
        }
        var usedBytes: Double?
        var reservedBytes: Double?
        var celsius: Double?
        /// `gigahertz` as a part of the highest clock.
        var clock: Double?
        var gigahertz: Double?
        var framesPerSecond: Double?
    }

    struct Memory: Equatable, Sendable {
        var pressure: Double?
        var app: Double
        var wired: Double
        var compressed: Double
        var used: Double { app + wired + compressed }
    }

    struct Disk: Equatable, Sendable {
        var name: String
        var used: Double
        var availableBytes: Int64
        var isNetwork = false
    }

    /// Bytes per second.
    struct Rates: Equatable, Sendable {
        var up: Double
        var down: Double

        static func + (left: Rates, right: Rates) -> Rates { Rates(up: left.up + right.up, down: left.down + right.down) }
    }

    struct Battery: Equatable, Sendable {
        enum State: Sendable { case charging, notCharging, onBattery }
        var level: Double
        var state: State
        /// Until empty on battery, until full while charging. nil while macOS still works it out.
        var minutes: Int?

        /// More than this into the battery is charging.
        private static let leastWatts = 1.0

        /// macOS can still say "not charging" while the battery already takes 55 W (seen 2026-12-27): the sensor is right.
        func charging(at watts: Double?) -> Battery {
            guard state == .notCharging, let watts, watts > Self.leastWatts else { return self }
            return Battery(level: level, state: .charging)
        }
    }

    var cpu: CPU
    var gpu: GPU
    var memory: Memory
    var disk: Disk?
    /// Read counts as up, write as down, the way the graph draws them.
    var diskRates: Rates?
    var network: Rates?
    /// Mean speed of the fans between idle and their maximum; nil on a Mac without fans.
    var fans: Double?
    /// nil on a Mac without a battery.
    var battery: Battery?
}

/// What the graphs draw, oldest first.
struct History: Equatable, Sendable {
    static let length = 90

    var cpu: [(user: Double, system: Double)] = []
    var disk: [Reading.Rates] = []
    var network: [Reading.Rates] = []

    func adding(_ reading: Reading) -> History {
        History(
            cpu: Self.append((reading.cpu.user, reading.cpu.system), to: cpu),
            disk: reading.diskRates.map { Self.append($0, to: disk) } ?? disk,
            network: reading.network.map { Self.append($0, to: network) } ?? network
        )
    }

    private static func append<Value>(_ value: Value, to values: [Value]) -> [Value] {
        Array((values + [value]).suffix(length))
    }

    static func == (left: History, right: History) -> Bool {
        left.disk == right.disk && left.network == right.network && left.cpu.elementsEqual(right.cpu, by: ==)
    }
}
