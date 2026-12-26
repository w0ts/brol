import Foundation

/// Clock speeds and shown frames, from Apple's private IOReport library: there is no public way to them without
/// root. Everything stays nil if a macOS version drops or changes it.
/// The channels and the clock tables are as macmon and Stats read them (Monitor-NOTICE.txt).
final class PerformanceReport {
    struct Result {
        var cpuGigahertz: Double?
        var gpuGigahertz: Double?
        var gpuClock: Double?
        var gpuLoad: Double?
        var framesPerSecond: Double?
    }

    private struct Library {
        typealias Copy = @convention(c) (CFString?, CFString?, UInt64, UInt64, UInt64) -> Unmanaged<CFMutableDictionary>?
        typealias Merge = @convention(c) (CFMutableDictionary, CFMutableDictionary, CFTypeRef?) -> Void
        typealias Subscribe = @convention(c) (
            UnsafeRawPointer?, CFMutableDictionary, UnsafeMutablePointer<Unmanaged<CFMutableDictionary>?>, UInt64, CFTypeRef?
        ) -> Unmanaged<AnyObject>?
        typealias Sample = @convention(c) (AnyObject, CFMutableDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
        typealias Delta = @convention(c) (CFDictionary, CFDictionary, CFTypeRef?) -> Unmanaged<CFDictionary>?
        typealias Text = @convention(c) (CFDictionary) -> Unmanaged<CFString>?
        typealias Count = @convention(c) (CFDictionary) -> Int32
        typealias StateText = @convention(c) (CFDictionary, Int32) -> Unmanaged<CFString>?
        typealias Number = @convention(c) (CFDictionary, Int32) -> Int64

        let copy: Copy, merge: Merge, subscribe: Subscribe, sample: Sample, delta: Delta
        let group: Text, channel: Text, stateCount: Count, stateName: StateText, stateTime: Number, number: Number

        init?() {
            guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
            func find<Function>(_ name: String) -> Function? {
                dlsym(handle, "IOReport\(name)").map { unsafeBitCast($0, to: Function.self) }
            }
            guard let copy: Copy = find("CopyChannelsInGroup"), let merge: Merge = find("MergeChannels"),
                  let subscribe: Subscribe = find("CreateSubscription"), let sample: Sample = find("CreateSamples"),
                  let delta: Delta = find("CreateSamplesDelta"), let group: Text = find("ChannelGetGroup"),
                  let channel: Text = find("ChannelGetChannelName"), let stateCount: Count = find("StateGetCount"),
                  let stateName: StateText = find("StateGetNameForIndex"),
                  let stateTime: Number = find("StateGetResidency"), let number: Number = find("SimpleGetIntegerValue")
            else { return nil }
            (self.copy, self.merge, self.subscribe, self.sample, self.delta) = (copy, merge, subscribe, sample, delta)
            (self.group, self.channel, self.stateCount) = (group, channel, stateCount)
            (self.stateName, self.stateTime, self.number) = (stateName, stateTime, number)
        }
    }

    private static let cpuGroup = "CPU Stats"
    private static let gpuGroup = "GPU Stats"
    private static let gpuChannel = "GPUPH"
    private static let displays = ["DCP", "DCP0", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"]

    private let library: Library
    private let channels: CFMutableDictionary
    private let subscription: AnyObject
    private let clocks = ClockTables()
    private var last: (sample: CFDictionary, time: Double)?

    init?() {
        guard let library = Library() else { return nil }
        let wanted = [(Self.cpuGroup, "CPU Core Performance States"), (Self.gpuGroup, "GPU Performance States")]
            + Self.displays.map { ($0, "swap") }
        let found = wanted.compactMap { library.copy($0.0 as CFString, $0.1 as CFString, 0, 0, 0)?.takeRetainedValue() }
        guard let channels = found.first else { return nil }
        for more in found.dropFirst() { library.merge(channels, more, nil) }
        var subscribed: Unmanaged<CFMutableDictionary>?
        let subscription = library.subscribe(nil, channels, &subscribed, 0, nil)?.takeRetainedValue()
        subscribed?.release()
        guard let subscription else { return nil }
        (self.library, self.channels, self.subscription) = (library, channels, subscription)
    }

    /// Forgets the last look, so that the next result does not cover the time in between.
    func restart() {
        last = nil
        _ = read()
    }

    /// What happened since the last call. nil the first time.
    func read() -> Result? {
        guard let sample = library.sample(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (sample, now) }
        guard let last, now > last.time,
              let delta = library.delta(last.sample, sample, nil)?.takeRetainedValue() as? [String: Any],
              let items = delta["IOReportChannels"] as? [NSDictionary] else { return nil }
        return result(items.map { $0 as CFDictionary }, seconds: now - last.time)
    }

    private func result(_ items: [CFDictionary], seconds: Double) -> Result {
        var cores: [(busy: Double, gigahertz: Double)] = []
        var frames: Int64?
        var result = Result()
        for item in items {
            switch text(library.group(item)) {
            case Self.cpuGroup:
                let table = text(library.channel(item)).contains("PCPU") ? clocks.performance : clocks.efficiency
                if let clock = residency(item).clock(table) { cores.append(clock) }
            case Self.gpuGroup where text(library.channel(item)) == Self.gpuChannel:
                let residency = residency(item)
                result.gpuLoad = residency.load
                guard let top = clocks.gpu.max(), let clock = residency.clock(clocks.gpu) else { continue }
                result.gpuGigahertz = clock.gigahertz
                result.gpuClock = clock.gigahertz / top
            case let group where Self.displays.contains(group):
                frames = (frames ?? 0) + library.number(item, 0)
            default:
                continue
            }
        }
        result.cpuGigahertz = Clocks.mean(cores)
        result.framesPerSecond = frames.map { Double($0) / seconds }
        return result
    }

    private func residency(_ item: CFDictionary) -> Residency {
        Residency(states: (0..<max(0, library.stateCount(item))).map {
            (text(library.stateName(item, $0)), Double(library.stateTime(item, $0)))
        })
    }

    private func text(_ value: Unmanaged<CFString>?) -> String {
        value.map { $0.takeUnretainedValue() as String } ?? ""
    }
}

/// The clock of each performance state, from the power manager's entry in the registry.
private struct ClockTables {
    let efficiency: [Double]
    let performance: [Double]
    let gpu: [Double]

    init() {
        func table(_ key: String) -> [Double]? {
            Registry.services("AppleARMIODevice") { Registry.property(key, of: $0) as? Data }.first.map(Clocks.table)
        }
        // From the M5 on, the CPU's tables have other numbers, listed by cluster.
        let clusters = Registry.services("AppleARMIODevice") { Registry.property("acc-clusters", of: $0) as? Data }.first
        let byTier = Clocks.tables(ofClusters: clusters ?? Data()).compactMap { table("voltage-states\($0)-sram") }
        efficiency = table("voltage-states1-sram") ?? byTier.dropLast().last ?? []
        performance = table("voltage-states5-sram") ?? byTier.last ?? []
        gpu = table("voltage-states9-sram") ?? table("voltage-states9") ?? []
    }
}
