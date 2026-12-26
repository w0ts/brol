import Foundation

/// Clock speeds, GPU load and shown frames.
final class PerformanceReport {
    struct Result {
        var efficiencyGigahertz: Double?
        var performanceGigahertz: Double?
        var gpuGigahertz: Double?
        var gpuClock: Double?
        var gpuLoad: Double?
        var framesPerSecond: Double?
    }

    private static let cpuGroup = "CPU Stats"
    private static let gpuGroup = "GPU Stats"
    private static let gpuChannel = "GPUPH"
    private static let displays = ["DCP", "DCP0", "DCPEXT0", "DCPEXT1", "DCPEXT2", "DCPEXT3"]

    private let subscription: ReportSubscription
    private let clocks = ClockTables()

    init?() {
        let wanted = [(Self.cpuGroup, "CPU Core Performance States"), (Self.gpuGroup, "GPU Performance States")]
            + Self.displays.map { ($0, "swap") }
        guard let subscription = ReportSubscription(wanted) else { return nil }
        self.subscription = subscription
    }

    func restart() { subscription.restart() }

    /// What happened since the last call. nil the first time.
    func read() -> Result? {
        guard let (items, seconds) = subscription.read(channel: { _ in true }) else { return nil }
        var efficiency: [(busy: Double, gigahertz: Double)] = [], performance = efficiency
        var frames: Int64?
        var result = Result()
        for item in items {
            switch item.group {
            case Self.cpuGroup where item.channel.contains("PCPU"):
                if let clock = item.residency.clock(clocks.performance) { performance.append(clock) }
            case Self.cpuGroup:
                if let clock = item.residency.clock(clocks.efficiency) { efficiency.append(clock) }
            case Self.gpuGroup where item.channel == Self.gpuChannel:
                result.gpuLoad = item.residency.load
                guard let top = clocks.gpu.max(), let clock = item.residency.clock(clocks.gpu) else { continue }
                result.gpuGigahertz = clock.gigahertz
                result.gpuClock = clock.gigahertz / top
            case let group where Self.displays.contains(group):
                frames = (frames ?? 0) + item.number
            default:
                continue
            }
        }
        result.efficiencyGigahertz = Clocks.mean(efficiency)
        result.performanceGigahertz = Clocks.mean(performance)
        result.framesPerSecond = frames.map { Double($0) / seconds }
        return result
    }
}

/// What the parts of the chip use, in watts.
final class EnergyReport {
    private static let channels = ["CPU Energy": "CPU", "GPU Energy": "Graphics", "ANE": "Neural Engine"]
    private let subscription: ReportSubscription

    init?() {
        guard let subscription = ReportSubscription([("Energy Model", nil)]) else { return nil }
        self.subscription = subscription
    }

    /// Since the last call; empty the first time.
    func read() -> [Details.Measure] {
        guard let (items, seconds) = subscription.read(channel: { Self.channels[$0] != nil }) else { return [] }
        return items.compactMap { item in
            guard let name = Self.channels[item.channel], let unit = Energy.joules(per: item.unit) else { return nil }
            return .init(id: name, value: Double(item.number) * unit / seconds, unit: .watts)
        }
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
