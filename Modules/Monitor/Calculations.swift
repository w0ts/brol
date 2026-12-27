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

enum Fans {
    /// Where the speed is between the fan's idle speed and its maximum.
    static func level(speed: Double, idle: Double, maximum: Double) -> Double? {
        maximum > idle ? min(1, max(0, (speed - idle) / (maximum - idle))) : nil
    }
}

enum Energy {
    static func joules(per unit: String) -> Double? { ["mJ": 1e-3, "uJ": 1e-6, "nJ": 1e-9][unit] }
}

/// The power list: the parts, what is left of the total, the total, and where it comes from.
enum Power {
    static let display = "Display", total = "Total Power", adapter = "Power Adapter", rest = "Everything Else"
    /// How many looks a second apart to average. The controller gives the total a second after the adapter's power, so
    /// single looks do not add up when the power changes.
    static let looks = 5
    private static let parts = ["CPU", "Graphics", "Neural Engine", "Memory", display]
    static let battery = "Battery"
    /// The whole list, to keep its place while it is measured.
    static let names = parts + [rest, total, adapter, battery]

    static func list(_ looks: [[String: Double]]) -> [(String, Double)] {
        func mean(_ name: String) -> Double? {
            let values = looks.compactMap { $0[name] }
            return values.isEmpty ? nil : values.reduce(0, +) / Double(values.count)
        }
        let known = parts.compactMap { part -> (String, Double)? in
            let value = part == "Memory" ? [mean(part), mean("Memory Controller")].compactMap { $0 } : [mean(part)].compactMap { $0 }
            guard !value.isEmpty else { return nil }
            let sum = value.reduce(0, +)
            // A CPU that uses nothing is a counter that does not count.
            return part == "CPU" && sum <= 0 ? nil : (part, sum)
        }
        guard let whole = mean(total) else { return known }
        let isComplete = known.contains { $0.0 == "CPU" }
        let left = isComplete ? [(rest, max(0, whole - known.reduce(0) { $0 + $1.1 }))] : []
        return known + left + [(total, whole)] + [mean(adapter).map { (adapter, $0) }].compactMap { $0 }
    }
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
