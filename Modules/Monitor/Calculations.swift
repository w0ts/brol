import Foundation

/// Time a core spent per state since it started; the counters wrap around.
struct CoreTicks: Equatable, Sendable {
    var user: UInt32
    var system: UInt32
    var idle: UInt32
    var nice: UInt32

    struct Share: Equatable, Sendable {
        var user: Double
        var system: Double
        var load: Double { user + system }
    }

    func share(since earlier: CoreTicks) -> Share {
        let user = Double(user &- earlier.user) + Double(nice &- earlier.nice)
        let system = Double(system &- earlier.system)
        let total = user + system + Double(idle &- earlier.idle)
        return total > 0 ? Share(user: user / total, system: system / total) : Share(user: 0, system: 0)
    }
}

enum Looks {
    /// Seconds. A look longer ago than this says nothing about now: its panel was closed in between.
    static let longestApart = 5.0
}

/// Two byte counters at one moment.
struct ByteCount: Equatable, Sendable {
    var up: UInt64
    var down: UInt64
    /// Seconds on any steady clock.
    var time: Double

    func recentRates(since earlier: ByteCount) -> Reading.Rates? {
        time - earlier.time <= Looks.longestApart ? rates(since: earlier) : nil
    }

    /// nil when a counter went back, as after a disk or an interface left.
    func rates(since earlier: ByteCount) -> Reading.Rates? {
        let seconds = time - earlier.time
        guard seconds > 0, up >= earlier.up, down >= earlier.down else { return nil }
        return Reading.Rates(up: Double(up - earlier.up) / seconds, down: Double(down - earlier.down) / seconds)
    }
}

/// How long a core or the GPU was in each of its performance states.
struct Residency: Equatable, Sendable {
    private static let idle: Set = ["IDLE", "DOWN", "OFF"]
    var states: [(name: String, time: Double)]

    /// Busy time, and the mean clock over it. nil when the states and the clocks do not match, or it never ran.
    func clock(_ table: [Double]) -> (busy: Double, gigahertz: Double)? {
        let active = states.filter { !Self.idle.contains($0.name) }.map(\.time)
        let busy = active.reduce(0, +)
        guard active.count == table.count, busy > 0 else { return nil }
        return (busy, zip(active, table).reduce(0) { $0 + $1.0 * $1.1 } / busy)
    }

    /// The part of the time it was not idle.
    var load: Double? {
        let total = states.reduce(0) { $0 + $1.time }
        let busy = states.filter { !Self.idle.contains($0.name) }.reduce(0) { $0 + $1.time }
        return total > 0 ? busy / total : nil
    }

    static func == (left: Residency, right: Residency) -> Bool { left.states.elementsEqual(right.states, by: ==) }
}

enum Clocks {
    /// GHz per performance state, from pairs of 32-bit clock and voltage. Older chips store Hz, newer ones kHz.
    static func table(_ data: Data) -> [Double] {
        let bytes = [UInt8](data)
        let raw = stride(from: 0, to: bytes.count - bytes.count % 8, by: 8).map { start in
            (0..<4).reduce(UInt32(0)) { $0 | UInt32(bytes[start + $1]) << (8 * UInt32($1)) }
        }.filter { $0 > 0 }
        let unit = (raw.max() ?? 0) > 100_000_000 ? 1e9 : 1e6
        return raw.map { Double($0) / unit }
    }

    /// The numbers of the CPU's tables from the slowest tier to the fastest. Each cluster takes 8 bytes: first the
    /// table, then the tier.
    static func tables(ofClusters data: Data) -> [Int] {
        let bytes = [UInt8](data)
        return stride(from: 0, to: bytes.count - bytes.count % 8, by: 8)
            .map { (table: Int(bytes[$0]), tier: bytes[$0 + 1]) }.sorted { $0.tier < $1.tier }.map(\.table)
    }

    /// The mean of several cores, each counting for the time it was busy.
    static func mean(_ clocks: [(busy: Double, gigahertz: Double)]) -> Double? {
        let busy = clocks.reduce(0) { $0 + $1.busy }
        return busy > 0 ? clocks.reduce(0) { $0 + $1.busy * $1.gigahertz } / busy : nil
    }
}

enum Temperatures {
    /// Sensors of a sleeping core answer with a few degrees.
    private static let plausible = 10.0...130.0

    static func mean(_ values: [Double]) -> Double? {
        let real = values.filter(plausible.contains)
        return real.isEmpty ? nil : real.reduce(0, +) / Double(real.count)
    }
}

enum Adapter {
    /// USB gives at least 5 V, and a weak cable takes some of it. Below this nothing is plugged in.
    private static let leastVolts = 4.0

    static func volts(_ sensor: Double?) -> Double? { sensor.flatMap { $0 >= leastVolts ? $0 : nil } }
}

/// From where on a part is warm, and hot. Apple gives no limits but the battery's surroundings (35°); these are Brol's
/// own, from what is usual: chips slow down near 100°, SSDs near 70° to 80°, and skin finds 42° hot.
struct HeatLimits: Equatable, Sendable {
    let warm: Double
    let hot: Double

    /// 0 when cool, 0.5 at warm, 1 at hot, and even in between. Cool is as far below warm as hot is above it.
    func heat(of celsius: Double) -> Double { min(1, max(0, 0.5 + (celsius - warm) / (hot - warm) / 2)) }

    static func limits(of kind: String) -> HeatLimits {
        switch kind {
        case "Battery": .init(warm: 35, hot: 45)
        case "Palm Rest": .init(warm: 36, hot: 42)
        case "Airflow": .init(warm: 50, hot: 65)
        case "SSD", "Thunderbolt": .init(warm: 50, hot: 70)
        case "Wi-Fi": .init(warm: 60, hot: 80)
        // The cores and the graphics.
        default: .init(warm: 70, hot: 95)
        }
    }
}

enum Fans {
    /// Where the speed is between the fan's idle speed and its maximum.
    static func level(speed: Double, idle: Double, maximum: Double) -> Double? {
        maximum > idle ? min(1, max(0, (speed - idle) / (maximum - idle))) : nil
    }
}

enum Energy {
    static func joules(per unit: String) -> Double? { ["mJ": 1e-3, "uJ": 1e-6, "nJ": 1e-9][unit] }
}

enum CoreSensors {
    /// Three sensors (low, middle, high) per point, two points per core, and per cluster three more points that belong
    /// to no core: how an M4 Max with 12 performance cores lists them, measured. nil for any other number of sensors.
    /// Sensors wake and sleep per cluster; which core of its cluster one belongs to is not known.
    static func byCore(_ keys: [String], cores: Int, clusters: Int = 2) -> [[String]]? {
        let perCore = 6, shared = 9
        guard cores > 0, cores % clusters == 0, keys.count == cores * perCore + clusters * shared else { return nil }
        let perCluster = keys.count / clusters
        return (0..<clusters).flatMap { cluster in
            (0..<cores / clusters).map { core in
                let first = cluster * perCluster + core * perCore
                return Array(keys[first..<first + perCore])
            }
        }
    }
}

enum VolumeUse {
    /// The volume's own data as a part of the disk, less what macOS clears on demand. Volumes on one Apple disk share
    /// its free space, so the space that is not free says little about one of them.
    static func used(ownBytes: Int64, freeBytes: Int64, availableBytes: Int64, totalBytes: Int64) -> Double {
        guard totalBytes > 0 else { return 0 }
        return min(1, max(0, Double(ownBytes - max(0, availableBytes - freeBytes)) / Double(totalBytes)))
    }
}
