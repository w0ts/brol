import Darwin
import Foundation
import IOKit.ps

/// Looks at the machine, away from the main thread. Rates and loads are since the look before.
actor Sampler {
    struct Sample: Sendable {
        var reading: Reading
        /// False when loads and rates are those of the look before, because it was too short ago.
        var isNew: Bool
    }

    /// Loads and rates over less than this say little.
    private static let shortest = 0.5

    // Lazy: made here, not on the main thread.
    private lazy var smc = SMC()
    private lazy var report = PerformanceReport()
    private lazy var gpuReport = GPULoadReport()
    private lazy var kinds = Sampler.coreKinds()
    private let memoryBytes = Double(ProcessInfo.processInfo.physicalMemory)
    private var ticks: [CoreTicks] = []
    private var disk: ByteCount?
    private var network: ByteCount?
    private var wasDetailed = false
    private var last: (reading: Reading, time: Double)?

    /// nil until there is something to compare with. Without `detailed` the values only the open panel shows are left
    /// out: they take the most work.
    func read(detailed: Bool) -> Sample? {
        let now = ProcessInfo.processInfo.systemUptime
        let known = last.flatMap { now - $0.time < Self.shortest ? $0.reading : nil }
        guard var reading = known ?? look() else { return nil }
        if known == nil { last = (reading, now) }
        if detailed { addDetails(to: &reading) }
        wasDetailed = detailed
        return Sample(reading: reading, isNew: known == nil)
    }

    private func look() -> Reading? {
        let cpu = cpu(), gpuLoad = gpuReport?.read()
        let diskNow = Self.diskBytes(), networkNow = Self.networkBytes()
        // No rate for one look, as after a disk left, is no reason for its card to go.
        let diskRates = diskNow.map { now in disk.flatMap(now.rates) ?? .init(up: 0, down: 0) }
        let networkRates = networkNow.map { now in network.flatMap(now.rates) ?? .init(up: 0, down: 0) }
        (disk, network) = (diskNow, networkNow)
        guard let cpu, let memory = memory() else { return nil }
        return Reading(cpu: cpu, gpu: .init(load: gpuLoad), memory: memory, diskRates: diskRates, network: networkRates, battery: battery())
    }

    private func addDetails(to reading: inout Reading) {
        if !wasDetailed { report?.restart() }
        let clocks = wasDetailed ? report?.read() : nil
        reading.cpu.efficiencyGigahertz = clocks?.efficiencyGigahertz
        reading.cpu.performanceGigahertz = clocks?.performanceGigahertz
        reading.cpu.celsius = smc?.cpuCelsius
        let gpuLoad = reading.gpu.load
        reading.gpu = gpu()
        reading.gpu.load = gpuLoad ?? reading.gpu.load
        reading.gpu.gigahertz = clocks?.gpuGigahertz
        reading.gpu.clock = clocks?.gpuClock
        reading.gpu.framesPerSecond = clocks?.framesPerSecond
        reading.gpu.celsius = smc?.gpuCelsius
        let fans = (smc?.fans ?? []).compactMap(\.level)
        reading.fans = fans.isEmpty ? nil : fans.reduce(0, +) / Double(fans.count)
        reading.disk = Reading.Disk(at: URL(fileURLWithPath: "/"))
        reading.cpu.loadAverages = Self.loadAverages()
    }

    // MARK: CPU

    private func cpu() -> Reading.CPU? {
        let now = Self.coreTicks()
        defer { ticks = now }
        guard !now.isEmpty, now.count == ticks.count else { return nil }
        let shares = zip(now, ticks).map { $0.share(since: $1) }
        let count = Double(shares.count)
        return Reading.CPU(
            user: shares.reduce(0) { $0 + $1.user } / count, system: shares.reduce(0) { $0 + $1.system } / count,
            cores: shares.enumerated().map {
                .init(kind: kinds.indices.contains($0.offset) ? kinds[$0.offset] : .performance, load: $0.element.load)
            }
        )
    }

    private static func loadAverages() -> [Double] {
        var values = [Double](repeating: 0, count: 3)
        return getloadavg(&values, 3) == 3 ? values : []
    }

    private static func coreTicks() -> [CoreTicks] {
        var count: natural_t = 0, size: mach_msg_type_number_t = 0
        var info: processor_info_array_t?
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        guard host_processor_info(host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS, let info else { return [] }
        defer {
            vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride))
        }
        return (0..<Int(count)).map { core in
            func value(_ state: Int32) -> UInt32 { UInt32(bitPattern: info[core * Int(CPU_STATE_MAX) + Int(state)]) }
            return CoreTicks(user: value(CPU_STATE_USER), system: value(CPU_STATE_SYSTEM),
                             idle: value(CPU_STATE_IDLE), nice: value(CPU_STATE_NICE))
        }
    }

    /// In the order of the core numbers.
    private static func coreKinds() -> [Reading.Core.Kind] {
        let cores = Registry.children(ofPath: "IODeviceTree:/cpus") { entry -> (id: UInt32, kind: Reading.Core.Kind)? in
            guard let type = Registry.property("cluster-type", of: entry) as? Data, let letter = type.first else { return nil }
            let id = (Registry.property("logical-cpu-id", of: entry) as? Data)
                .map { $0.prefix(4).reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) } }
            return (id ?? .max, letter == UInt8(ascii: "E") ? .efficiency : .performance)
        }
        return cores.sorted { $0.id < $1.id }.map(\.kind)
    }

    // MARK: Memory and GPU

    static func pages() -> vm_statistics64? {
        var pages = vm_statistics64()
        var size = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let host = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, host) }
        let status = withUnsafeMutablePointer(to: &pages) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(size)) {
                host_statistics64(host, HOST_VM_INFO64, $0, &size)
            }
        }
        return status == KERN_SUCCESS ? pages : nil
    }

    private func memory() -> Reading.Memory? {
        guard let pages = Self.pages() else { return nil }
        let page = Double(getpagesize())
        func part(_ count: some BinaryInteger) -> Double { Double(count) * page / memoryBytes }
        return Reading.Memory(
            pressure: Self.number("kern.memorystatus_level").map { 1 - Double($0) / 100 },
            app: max(0, part(pages.internal_page_count) - part(pages.purgeable_count)),
            wired: part(pages.wire_count), compressed: part(pages.compressor_page_count)
        )
    }

    private static func number(_ name: String) -> Int32? {
        var value: Int32 = 0
        var size = MemoryLayout<Int32>.size
        return sysctlbyname(name, &value, &size, nil, 0) == 0 ? value : nil
    }

    private func gpu() -> Reading.GPU {
        let statistics = Registry.services("IOAccelerator") {
            Registry.property("PerformanceStatistics", of: $0) as? [String: Any]
        }.first
        func value(_ key: String) -> Double? { (statistics?[key] as? NSNumber)?.doubleValue }
        return Reading.GPU(load: value("Device Utilization %").map { $0 / 100 },
                           usedBytes: value("In use system memory"), reservedBytes: value("Alloc system memory"))
    }

    // MARK: Disk, network, battery

    /// Disk images are left out: the disk that holds them counts their traffic too.
    private static func diskBytes() -> ByteCount? {
        let counts = Registry.services("IOBlockStorageDriver") { entry -> (UInt64, UInt64)? in
            let device = Registry.inherited("Device Characteristics", of: entry) as? [String: Any]
            guard device?["Product Name"] as? String != "Disk Image",
                  let statistics = Registry.property("Statistics", of: entry) as? [String: Any],
                  let read = statistics["Bytes (Read)"] as? NSNumber,
                  let written = statistics["Bytes (Write)"] as? NSNumber else { return nil }
            return (read.uint64Value, written.uint64Value)
        }
        return total(counts)
    }

    /// Ethernet and Wi-Fi. Tunnels and virtual machines are left out: their traffic goes through these too.
    private static func networkBytes() -> ByteCount? {
        var count: Int32 = 0
        var size = MemoryLayout<Int32>.size
        var name = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_SYSTEM, IFMIB_IFCOUNT]
        guard sysctl(&name, UInt32(name.count), &count, &size, nil, 0) == 0, count > 0 else { return nil }
        let counts = (1...count).compactMap { index -> (UInt64, UInt64)? in
            var data = ifmibdata()
            var size = MemoryLayout<ifmibdata>.size
            var name = [CTL_NET, PF_LINK, NETLINK_GENERIC, IFMIB_IFDATA, index, IFDATA_GENERAL]
            guard sysctl(&name, UInt32(name.count), &data, &size, nil, 0) == 0,
                  data.ifmd_data.ifi_type == UInt8(IFT_ETHER) else { return nil }
            let interface = withUnsafeBytes(of: data.ifmd_name) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            guard interface.hasPrefix("en") else { return nil }
            return (data.ifmd_data.ifi_obytes, data.ifmd_data.ifi_ibytes)
        }
        return total(counts)
    }

    private static func total(_ counts: [(UInt64, UInt64)]) -> ByteCount? {
        guard !counts.isEmpty else { return nil }
        return ByteCount(up: counts.reduce(0) { $0 &+ $1.0 }, down: counts.reduce(0) { $0 &+ $1.1 },
                         time: ProcessInfo.processInfo.systemUptime)
    }

    private func battery() -> Reading.Battery? {
        guard let battery = Self.battery() else { return nil }
        // The sensor is only asked when its answer counts.
        return battery.state == .notCharging ? battery.charging(at: smc?.batteryWatts) : battery
    }

    static func battery() -> Reading.Battery? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let sources = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        let batteries = sources.compactMap {
            IOPSGetPowerSourceDescription(info, $0)?.takeUnretainedValue() as? [String: Any]
        }
        return batteries.first { $0[kIOPSTypeKey] as? String == kIOPSInternalBatteryType }.flatMap(Reading.Battery.init(description:))
    }
}

extension Reading.Disk {
    /// The volume at `url`, with the space macOS would clear on demand counted as available.
    init?(at url: URL) {
        let keys: Set<URLResourceKey> = [.volumeNameKey, .volumeTotalCapacityKey, .volumeAvailableCapacityKey, .volumeIsLocalKey,
                                         .volumeAvailableCapacityForImportantUsageKey]
        guard let values = try? url.resourceValues(forKeys: keys), let name = values.volumeName,
              let total = values.volumeTotalCapacity, total > 0 else { return nil }
        // 0 on file systems other than Apple's.
        let onDemand = values.volumeAvailableCapacityForImportantUsage ?? 0
        let free = Int64(values.volumeAvailableCapacity ?? 0)
        let available = onDemand > 0 ? onDemand : free
        // The User's files are on a volume of their own, shown as one with the system.
        let parts = url.path == "/" ? ["/", "/System/Volumes/Data"] : [url.path]
        let own = parts.compactMap(Self.ownBytes).reduce(0, +)
        let used = own > 0
            ? VolumeUse.used(ownBytes: own, freeBytes: free, availableBytes: available, totalBytes: Int64(total))
            : min(1, max(0, 1 - Double(available) / Double(total)))
        self.init(name: name, used: used, availableBytes: available, isNetwork: values.volumeIsLocal == false)
    }

    private static func ownBytes(of path: String) -> Int64? {
        var wanted = attrlist()
        wanted.bitmapcount = u_short(ATTR_BIT_MAP_COUNT)
        wanted.volattr = attrgroup_t(ATTR_VOL_SPACEUSED) | attrgroup_t(ATTR_VOL_INFO)
        // The answer's length, then the value.
        var answer = [UInt8](repeating: 0, count: 12)
        guard getattrlist(path, &wanted, &answer, answer.count, 0) == 0 else { return nil }
        return answer.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: 4, as: Int64.self) }
    }
}

extension Reading.Battery {
    /// From what macOS tells about a power source.
    init?(description: [String: Any]) {
        func number(_ key: String) -> NSNumber? { description[key] as? NSNumber }
        guard let level = number(kIOPSCurrentCapacityKey)?.doubleValue,
              let full = number(kIOPSMaxCapacityKey)?.doubleValue, full > 0 else { return nil }
        let isPlugged = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
        let isCharging = description[kIOPSIsChargingKey] as? Bool ?? false
        let state: State = isCharging ? .charging : isPlugged ? .notCharging : .onBattery
        let time = number(isCharging ? kIOPSTimeToFullChargeKey : kIOPSTimeToEmptyKey)?.intValue
        // -1 while macOS works it out.
        self.init(level: level / full, state: state, minutes: state == .notCharging ? nil : time.flatMap { $0 > 0 ? $0 : nil })
    }
}
