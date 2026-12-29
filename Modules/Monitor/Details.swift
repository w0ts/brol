import Foundation

/// A part of the machine with a sub panel of its own.
enum Section: CaseIterable, Sendable {
    case cpu, gpu, memory, disk, network, sensors, battery
}

struct ProcessUse: Equatable, Sendable, Identifiable {
    let id: Int32
    /// The executable, or only its name where macOS gives no more.
    let path: String
    /// CPU: part of all cores. Memory: bytes. Disk and network: bytes per second, both ways. Battery: watts.
    var value: Double
    /// Disk and network only.
    var rates: Reading.Rates?

    /// The app's name for its main process, else the executable's.
    var name: String {
        if path == "kernel_task" { return "macOS" }
        let parts = path.split(separator: "/").map(String.init)
        if let last = parts.last, last.hasSuffix(".app") { return String(last.dropLast(4)) }
        // Tools that keep each version in a file of its own, as Claude Code does.
        if parts.count > 2, parts[parts.count - 2] == "versions" { return parts[parts.count - 3] }
        guard let app = parts.firstIndex(where: { $0.hasSuffix(".app") }), parts.count == app + 4,
              parts[app + 1] == "Contents", parts[app + 2] == "MacOS" else { return parts.last ?? path }
        return String(parts[app].dropLast(4))
    }

    /// The outermost app around the executable.
    var appPath: String? {
        path.hasSuffix(".app") ? path : path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" }
    }
}

/// What only a sub panel shows. Each section fills in its own part.
struct Details: Equatable, Sendable {
    struct Temperature: Equatable, Sendable, Identifiable {
        let id: String
        /// Of every sensor of this kind; a sleeping core that was not awake yet has none.
        let celsius: [Double]
        var mean: Double? { celsius.isEmpty ? nil : celsius.reduce(0, +) / Double(celsius.count) }
        /// nil for a single sensor: it has no range.
        var range: ClosedRange<Double>? {
            guard celsius.count > 1, let low = celsius.min(), let high = celsius.max() else { return nil }
            return low...high
        }
    }

    struct Fan: Equatable, Sendable, Identifiable {
        let id: String
        /// Turns per minute.
        let speed: Double
        /// Between idle and the maximum.
        let level: Double?
    }

    struct Measure: Equatable, Sendable, Identifiable {
        enum Unit: String, Sendable { case watts = "W", volts = "V" }
        let id: String
        let value: Double
        let unit: Unit
    }

    struct Port: Equatable, Sendable, Identifiable {
        /// macOS's number of the port.
        let id: Int
        /// Where it is on the Mac: Left Back.
        let name: String
        let device: String?
        /// Out of the Mac; nil without anything that takes power, and until macOS tells.
        let watts: Double?
        /// Measured at the port, as old as the watts.
        var volts: Double?
    }

    struct Address: Equatable, Sendable, Identifiable {
        var id: String { interface + text }
        let interface: String
        let text: String
        private var isIPv6: Bool { text.contains(":") }

        /// One IPv4 and one IPv6 address per interface: macOS keeps several temporary IPv6 ones.
        static func main(of all: [Address]) -> [Address] {
            Dictionary(grouping: all, by: \.interface).sorted { $0.key < $1.key }.flatMap { _, own in
                [own.first { !$0.isIPv6 }, own.first { $0.isIPv6 }].compactMap { $0 }
            }
        }
    }

    struct Battery: Equatable, Sendable {
        /// What a full charge holds now, as a part of what it held when new.
        var health: Double?
        var cycles: Int?
        var celsius: Double?
    }

    /// What the boxes of the power diagram tell beside their watts.
    struct Supply: Equatable, Sendable {
        /// nil without an adapter.
        var adapterVolts: Double?
        /// The watts the adapter says it can give.
        var adapterRating: Int?
        /// Of the power bus everything in the Mac is fed from.
        var railVolts: Double?
        var batteryVolts: Double?
    }

    var section: Section
    /// nil while two looks to compare are still missing.
    var processes: [ProcessUse]?
    var uptime: TimeInterval?
    var swapBytes: UInt64?
    /// Bytes per second read back from the disk, and written to it.
    var paging: Reading.Rates?
    var volumes: [Reading.Disk] = []
    var addresses: [Address] = []
    var temperatures: [Details.Temperature] = []
    var power: PowerUse?
    /// What was used takes two looks to know.
    var isMeasuringPower = false
    var supply = Supply()
    var fans: [Fan] = []
    var battery: Details.Battery?
}

enum ProcessList {
    static let length = 8

    struct Entry: Equatable {
        let pid: Int32
        /// Percent of one core.
        let cpu: Double
        let residentBytes: Double
        let path: String
    }

    /// Lines of `ps -o pid=,pcpu=,rss=,comm=`; the last column may hold spaces.
    static func parse(_ text: String) -> [Entry] {
        text.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 3, omittingEmptySubsequences: true)
            guard fields.count == 4, let pid = Int32(fields[0]), let cpu = Double(fields[1]), let kilobytes = Double(fields[2]) else { return nil }
            return Entry(pid: pid, cpu: cpu, residentBytes: kilobytes * 1024, path: fields[3].trimmingCharacters(in: .whitespaces))
        }
    }

    /// An app and all its helpers count as one.
    static func top(_ uses: [ProcessUse]) -> [ProcessUse] {
        let active = uses.filter { $0.value > 0 }
        let apps = Dictionary(grouping: active.filter { $0.appPath != nil }) { $0.appPath ?? "" }.map { app, own in
            ProcessUse(id: own.map(\.id).min() ?? 0, path: app, value: own.reduce(0) { $0 + $1.value },
                       rates: own.first?.rates == nil ? nil : own.compactMap(\.rates).reduce(.init(up: 0, down: 0), +))
        }
        return Array((active.filter { $0.appPath == nil } + apps).sorted { ($0.value, $1.id) > ($1.value, $0.id) }.prefix(length))
    }
}

/// The energy each process used so far, at the last few looks.
struct EnergyLooks: Equatable, Sendable {
    /// Seconds the watts are a mean of: from one look to the next the list would jump. Holds two looks with a closed panel.
    static let span = 15.0
    /// Less is shown as 0.
    static let leastWatts = 0.0005

    private struct Look: Equatable {
        let nanojoules: [Int32: UInt64]
        let time: Double
    }

    private var looks: [Look] = []

    func adding(_ nanojoules: [Int32: UInt64], time: Double) -> EnergyLooks {
        var next = self
        next.looks = looks.filter { time - $0.time <= Self.span } + [Look(nanojoules: nanojoules, time: time)]
        return next
    }

    /// Of the processes that still run, each since the first look that has it. nil while there is only one look.
    var watts: [Int32: Double]? {
        guard looks.count > 1, let last = looks.last else { return nil }
        return last.nanojoules.reduce(into: [:]) { watts, entry in
            guard let first = looks.first(where: { $0.nanojoules[entry.key] != nil }), let before = first.nanojoules[entry.key],
                  last.time > first.time, entry.value >= before else { return }
            let mean = Double(entry.value - before) / 1e9 / (last.time - first.time)
            if mean >= Self.leastWatts { watts[entry.key] = mean }
        }
    }
}

/// Counters per process at one moment.
struct ProcessCounters: Equatable, Sendable {
    /// Seconds. More than between two looks with a closed panel.
    static let longestApart = 15.0

    struct Bytes: Equatable, Sendable {
        /// Read from the disk, or sent.
        var up: UInt64
        /// Written, or received.
        var down: UInt64
    }

    var bytes: [Int32: Bytes]
    var time: Double

    /// nil when the look before is too old: the displays were off in between.
    func recentRates(since earlier: ProcessCounters) -> [Int32: Reading.Rates]? {
        time - earlier.time <= Self.longestApart ? rates(since: earlier) : nil
    }

    /// Bytes per second of the processes that were there both times.
    func rates(since earlier: ProcessCounters) -> [Int32: Reading.Rates] {
        let seconds = time - earlier.time
        guard seconds > 0 else { return [:] }
        return bytes.reduce(into: [:]) { rates, entry in
            guard let before = earlier.bytes[entry.key], entry.value.up >= before.up, entry.value.down >= before.down else { return }
            rates[entry.key] = .init(up: Double(entry.value.up - before.up) / seconds, down: Double(entry.value.down - before.down) / seconds)
        }
    }

    /// Lines of `nettop -P -x -J bytes_in,bytes_out`: name.pid,in,out, where the name may hold dots and commas.
    static func network(_ text: String, time: Double) -> ProcessCounters {
        let bytes = text.split(separator: "\n").reduce(into: [Int32: Bytes]()) { bytes, line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).dropLast()
            guard fields.count >= 3, let out = UInt64(fields[fields.count - 1]), let received = UInt64(fields[fields.count - 2]),
                  let pid = fields[fields.count - 3].split(separator: ".").last.flatMap({ Int32($0) }) else { return }
            bytes[pid] = Bytes(up: out, down: received)
        }
        return ProcessCounters(bytes: bytes, time: time)
    }
}
