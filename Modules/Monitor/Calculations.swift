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

/// Two byte counters at one moment.
struct ByteCount: Equatable, Sendable {
    var up: UInt64
    var down: UInt64
    /// Seconds on any steady clock.
    var time: Double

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
    /// Mean speed as a part of the maximum. nil without fans.
    static func level(_ fans: [(speed: Double, maximum: Double)]) -> Double? {
        let levels = fans.filter { $0.maximum > 0 }.map { min(1, max(0, $0.speed / $0.maximum)) }
        return levels.isEmpty ? nil : levels.reduce(0, +) / Double(levels.count)
    }
}
