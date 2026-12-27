import BrolKit
import Darwin
import Foundation
import os

private let log = Logger(subsystem: "io.github.w0ts.brol", category: "Monitor")

/// Reads what the sub panels show. What needs two looks to compare is looked at before a sub panel opens.
actor DetailReader {
    private static let timeout: TimeInterval = 15
    /// Rates over less than this say little.
    private static let shortest = 1.0

    // Lazy: made here, not on the main thread.
    private lazy var smc = SMC()
    private lazy var sensors = smc.map { Sensors(smc: $0, performanceCores: Self.performanceCores()) }
    private let cores = Double(ProcessInfo.processInfo.processorCount)
    private var disk: ProcessCounters?
    private var diskRates: [Int32: Reading.Rates]?
    private var energy = EnergyLooks()
    private var network: ProcessCounters?
    private var networkRates: [Int32: Reading.Rates]?
    private var pages: ByteCount?
    private var paging: Reading.Rates?

    /// Before a new look at the panel: what is known about the sensors is from before it was closed.
    func forget() {
        (pages, paging) = (nil, nil)
        sensors?.forget()
    }

    func read(_ section: Section) async -> Details {
        var details = Details(section: section)
        switch section {
        case .cpu:
            details.processes = ProcessList.top(await processes().map { .init(id: $0.pid, path: $0.path, value: $0.cpu / 100 / cores) })
            details.load = Self.loadAverages()
            details.uptime = Self.uptime()
        case .memory:
            details.processes = ProcessList.top(await processes().map {
                .init(id: $0.pid, path: $0.path, value: Self.usage(of: $0.pid).map { Double($0.ri_phys_footprint) } ?? $0.residentBytes)
            })
            details.swapBytes = Self.swapBytes()
            details.paging = paging
        case .disk:
            details.processes = diskRates.map(Self.named)
            details.volumes = Self.volumes()
        case .network:
            details.processes = networkRates.map(Self.named)
            details.addresses = Details.Address.main(of: Self.addresses())
        case .sensors:
            let battery = battery()
            details.temperatures = sensors?.temperatures() ?? []
            details.power = sensors?.power(battery: battery?.watts) ?? []
            details.isMeasuringPower = sensors?.isMeasuringPower ?? false
            details.currents = sensors?.currents(battery: battery?.amperes) ?? []
            details.voltages = sensors?.voltages(battery: battery?.volts) ?? []
            details.fans = smc?.fans ?? []
            details.ports = USBPorts.read()
        case .battery:
            let battery = battery()
            details.battery = battery
            details.power = sensors?.power(battery: battery?.watts) ?? []
            details.isMeasuringPower = sensors?.isMeasuringPower ?? false
            details.ports = USBPorts.read().filter { $0.watts != nil }
            details.processes = energy.watts.map { ProcessList.top($0.compactMap { id, watts in Self.path(of: id).map { .init(id: id, path: $0, value: watts) } }) }
        case .gpu:
            details.power = (sensors?.power(battery: nil) ?? []).filter { $0.id == "Graphics" }
        }
        return details
    }

    // MARK: Processes

    private func processes() async -> [ProcessList.Entry] {
        ProcessList.parse(await output("/bin/ps", ["-A", "-o", "pid=,pcpu=,rss=,comm="]))
    }

    /// Disk and energy. Only the User's own processes: macOS does not tell about the others without root. Takes a millisecond.
    func lookAtProcesses() {
        let time = ProcessInfo.processInfo.systemUptime
        if let disk, time - disk.time < Self.shortest { return }
        let usages = Self.allProcesses().reduce(into: [Int32: rusage_info_v6]()) { $0[$1] = Self.usage(of: $1) }
        energy = energy.adding(usages.mapValues(\.ri_energy_nj), time: time)
        let now = ProcessCounters(bytes: usages.mapValues { .init(up: $0.ri_diskio_bytesread, down: $0.ri_diskio_byteswritten) }, time: time)
        diskRates = disk.flatMap(now.recentRates)
        disk = now
    }

    /// Memory, and the sensors: cores that sleep when their sub panel opens then have a temperature from before.
    func lookAround() {
        sensors?.look()
        let now = Self.pageBytes()
        paging = now.flatMap { now in pages.flatMap(now.recentRates) }
        pages = now
    }

    /// Takes about five seconds, nearly all of it waiting in `nettop`.
    func lookAtNetwork() async {
        let text = await output("/usr/bin/nettop", ["-P", "-x", "-L", "1", "-J", "bytes_in,bytes_out"])
        guard !Task.isCancelled, !text.isEmpty else { return }
        let now = ProcessCounters.network(text, time: ProcessInfo.processInfo.systemUptime)
        if let network { networkRates = now.rates(since: network) }
        network = now
    }

    private static func named(_ rates: [Int32: Reading.Rates]) -> [ProcessUse] {
        ProcessList.top(rates.filter { $0.value.up + $0.value.down > 0 }.compactMap { id, rates in
            path(of: id).map { ProcessUse(id: id, path: $0, value: rates.up + rates.down, rates: rates) }
        })
    }

    private func output(_ tool: String, _ arguments: [String]) async -> String {
        do {
            return try await CommandRunner.run(tool, arguments, timeout: Self.timeout).output
        } catch is CancellationError {
            return ""
        } catch {
            log.error("\(tool, privacy: .public): \(error.localizedDescription, privacy: .public)")
            return ""
        }
    }

    private static func allProcesses() -> [Int32] {
        let room = Int(proc_listallpids(nil, 0)) + 64
        var pids = [Int32](repeating: 0, count: room)
        let count = proc_listallpids(&pids, Int32(room * MemoryLayout<Int32>.stride))
        return Array(pids.prefix(max(0, Int(count))))
    }

    private static func usage(of pid: Int32) -> rusage_info_v6? {
        var usage = rusage_info_v6()
        let status = withUnsafeMutablePointer(to: &usage) { pointer in
            pointer.withMemoryRebound(to: rusage_info_t?.self, capacity: 1) { proc_pid_rusage(pid, RUSAGE_INFO_V6, $0) }
        }
        return status == 0 ? usage : nil
    }

    /// nil for a process that has quit since the look.
    private static func path(of pid: Int32) -> String? {
        var buffer = [UInt8](repeating: 0, count: 4 * Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        if length > 0 { return String(decoding: buffer.prefix(Int(length)), as: UTF8.self) }
        let name = proc_name(pid, &buffer, UInt32(buffer.count))
        return name > 0 ? String(decoding: buffer.prefix(Int(name)), as: UTF8.self) : nil
    }

    // MARK: System

    private static func loadAverages() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        return getloadavg(&values, 3) == 3 ? values : []
    }

    /// Since the start, sleep included.
    private static func uptime() -> TimeInterval? {
        var start = timeval()
        var size = MemoryLayout<timeval>.size
        guard sysctlbyname("kern.boottime", &start, &size, nil, 0) == 0 else { return nil }
        return Date().timeIntervalSince1970 - TimeInterval(start.tv_sec)
    }

    private static func swapBytes() -> UInt64? {
        var swap = xsw_usage()
        var size = MemoryLayout<xsw_usage>.size
        return sysctlbyname("vm.swapusage", &swap, &size, nil, 0) == 0 ? swap.xsu_used : nil
    }

    /// Since the start: pages read back, and pages written out.
    private static func pageBytes() -> ByteCount? {
        guard let pages = Sampler.pages() else { return nil }
        let size = UInt64(getpagesize())
        return ByteCount(up: pages.pageins * size, down: pages.pageouts * size, time: ProcessInfo.processInfo.systemUptime)
    }

    private static func performanceCores() -> Int {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname("hw.perflevel0.physicalcpu", &count, &size, nil, 0) == 0 ? Int(count) : 0
    }

    private static func volumes() -> [Reading.Disk] {
        let keys: [URLResourceKey] = [.volumeIsBrowsableKey]
        return (FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: keys, options: .skipHiddenVolumes) ?? [])
            .compactMap(Reading.Disk.init(at:))
    }

    /// Of Ethernet and Wi-Fi, without the link-local ones every interface has.
    private static func addresses() -> [Details.Address] {
        var first: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&first) == 0 else { return [] }
        defer { freeifaddrs(first) }
        return sequence(first: first, next: { $0?.pointee.ifa_next }).compactMap { entry in
            guard let entry = entry?.pointee, let address = entry.ifa_addr,
                  [AF_INET, AF_INET6].contains(Int32(address.pointee.sa_family)) else { return nil }
            let interface = String(cString: entry.ifa_name)
            var text = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard interface.hasPrefix("en"), getnameinfo(address, socklen_t(address.pointee.sa_len), &text, socklen_t(text.count),
                                                         nil, 0, NI_NUMERICHOST) == 0 else { return nil }
            let name = String(decoding: text.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
            return name.hasPrefix("fe80") ? nil : Details.Address(interface: interface, text: name)
        }
    }

    private func battery() -> Details.Battery? {
        Registry.services("AppleSmartBattery") { entry -> Details.Battery? in
            func number(_ key: String) -> NSNumber? { Registry.property(key, of: entry) as? NSNumber }
            let adapter = Registry.property("AdapterDetails", of: entry) as? [String: Any]
            var battery = Details.Battery(cycles: number("CycleCount")?.intValue, celsius: smc?.batteryCelsius,
                                          adapterWatts: (adapter?["Watts"] as? NSNumber)?.intValue)
            let cells = Registry.property("BatteryData", of: entry) as? [String: Any]
            if let now = (cells?["NominalChargeCapacity"] as? NSNumber)?.doubleValue,
               let new = (cells?["DesignCapacity"] as? NSNumber)?.doubleValue, new > 0 {
                battery.health = min(1, now / new)
            }
            if let volts = number("Voltage")?.doubleValue, let amperes = number("InstantAmperage")?.int64Value {
                (battery.volts, battery.amperes) = (volts / 1_000, Double(amperes) / 1_000)
                battery.watts = volts * Double(amperes) / 1_000_000
            }
            return battery
        }.first
    }
}
