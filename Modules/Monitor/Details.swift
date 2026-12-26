import Foundation

/// A part of the machine with a sub panel of its own.
enum Section: CaseIterable, Sendable {
    case cpu, gpu, memory, disk, network, sensors, battery
}

struct ProcessUse: Equatable, Sendable, Identifiable {
    let id: Int32
    /// The executable, or only its name where macOS gives no more.
    let path: String
    /// CPU: part of all cores. Memory: bytes. Disk and network: bytes per second.
    var value: Double

    /// The app's name for its main process, else the executable's.
    var name: String {
        let parts = path.split(separator: "/").map(String.init)
        guard let app = parts.firstIndex(where: { $0.hasSuffix(".app") }), parts.count == app + 4,
              parts[app + 1] == "Contents", parts[app + 2] == "MacOS" else { return parts.last ?? path }
        return String(parts[app].dropLast(4))
    }

    /// The outermost app around the executable.
    var appPath: String? { path.range(of: ".app/").map { String(path[..<$0.lowerBound]) + ".app" } }
}

/// What only a sub panel shows. Each section fills in its own part.
struct Details: Equatable, Sendable {
    struct Temperature: Equatable, Sendable, Identifiable {
        let id: String
        let celsius: Double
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
        /// Into the battery when positive, out of it when negative.
        var watts: Double?
        var adapterWatts: Int?
    }

    var section: Section
    /// nil while two looks to compare are still missing.
    var processes: [ProcessUse]?
    var load: [Double] = []
    var uptime: TimeInterval?
    var swapBytes: UInt64?
    var volumes: [Reading.Disk] = []
    var addresses: [Address] = []
    var temperatures: [Details.Temperature] = []
    /// Turns per minute.
    var fans: [Double] = []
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

    static func top(_ uses: [ProcessUse]) -> [ProcessUse] {
        Array(uses.filter { $0.value > 0 }.sorted { ($0.value, $1.id) > ($1.value, $0.id) }.prefix(length))
    }
}

/// Counters per process at one moment.
struct ProcessCounters: Equatable, Sendable {
    var bytes: [Int32: UInt64]
    var time: Double

    /// Longer ago than this, a look says nothing about now.
    private static let longest = 5.0

    /// nil when the look before is too old: the sub panel was closed in between.
    func recentRates(since earlier: ProcessCounters) -> [Int32: Double]? {
        time - earlier.time <= Self.longest ? rates(since: earlier) : nil
    }

    /// Bytes per second of the processes that were there both times.
    func rates(since earlier: ProcessCounters) -> [Int32: Double] {
        let seconds = time - earlier.time
        guard seconds > 0 else { return [:] }
        return bytes.reduce(into: [:]) { rates, entry in
            guard let before = earlier.bytes[entry.key], entry.value >= before else { return }
            rates[entry.key] = Double(entry.value - before) / seconds
        }
    }

    /// Lines of `nettop -P -x -J bytes_in,bytes_out`: name.pid,in,out, where the name may hold dots and commas.
    static func network(_ text: String, time: Double) -> ProcessCounters {
        let bytes = text.split(separator: "\n").reduce(into: [Int32: UInt64]()) { bytes, line in
            let fields = line.split(separator: ",", omittingEmptySubsequences: false).dropLast()
            guard fields.count >= 3, let out = UInt64(fields[fields.count - 1]), let received = UInt64(fields[fields.count - 2]),
                  let pid = fields[fields.count - 3].split(separator: ".").last.flatMap({ Int32($0) }) else { return }
            bytes[pid] = out &+ received
        }
        return ProcessCounters(bytes: bytes, time: time)
    }
}
