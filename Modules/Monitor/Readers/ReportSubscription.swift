import Foundation

/// Counters from Apple's private IOReport library: there is no public way to them without root. nil if a macOS version
/// drops or changes it. The channels are as macmon and Stats read them (Monitor-NOTICE.txt).
final class ReportSubscription {
    /// One counter, or one set of states, over the time between two looks.
    struct Item {
        let group: String
        let channel: String
        let unit: String
        let number: Int64
        /// Of a counter with several numbers; empty for the others.
        let list: [Int64]
        let residency: Residency
    }

    /// How a counter with several numbers is marked, and how many it holds at most.
    private static let listFormat: Int32 = 4, listPlaces: Int32 = 4

    private let library: Library
    private let channels: CFMutableDictionary
    private let subscription: AnyObject
    private var last: (sample: CFDictionary, time: Double)?

    /// A group without a subgroup is taken whole.
    convenience init?(_ wanted: [(group: String, subgroup: String?)]) {
        guard let library = Library() else { return nil }
        let found = wanted.compactMap { library.copy($0.group as CFString, $0.subgroup as CFString?, 0, 0, 0)?.takeRetainedValue() }
        guard let channels = found.first else { return nil }
        for more in found.dropFirst() { library.merge(channels, more, nil) }
        self.init(library, channels)
    }

    /// Channels that no driver lists.
    convenience init?(unlisted channels: [NSMutableDictionary]) {
        guard !channels.isEmpty, let library = Library() else { return nil }
        self.init(library, NSMutableDictionary(dictionary: ["IOReportChannels": NSMutableArray(array: channels)]))
    }

    private init?(_ library: Library, _ channels: CFMutableDictionary) {
        var subscribed: Unmanaged<CFMutableDictionary>?
        let subscription = library.subscribe(nil, channels, &subscribed, 0, nil)?.takeRetainedValue()
        subscribed?.release()
        guard let subscription else { return nil }
        (self.library, self.channels, self.subscription) = (library, channels, subscription)
    }

    /// Forgets the last look, so that the next result does not cover the time in between.
    func restart() {
        last = nil
        _ = read { _ in true }
    }

    /// What happened since the last call. nil the first time, and when that was too long ago.
    func read(channel isWanted: (String) -> Bool) -> (items: [Item], seconds: Double)? {
        guard let sample = library.sample(subscription, channels, nil)?.takeRetainedValue() else { return nil }
        let now = ProcessInfo.processInfo.systemUptime
        defer { last = (sample, now) }
        guard let last, now > last.time, now - last.time <= Looks.longestApart,
              let delta = library.delta(last.sample, sample, nil)?.takeRetainedValue() as? [String: Any],
              let items = delta["IOReportChannels"] as? [NSDictionary] else { return nil }
        return (items.compactMap { entry in
            let item = entry as CFDictionary
            let channel = text(library.channel(item))
            guard isWanted(channel) else { return nil }
            return Item(group: text(library.group(item)), channel: channel,
                        unit: text(library.unit(item)).trimmingCharacters(in: .whitespaces),
                        number: library.number(item, 0), list: list(item), residency: residency(item))
        }, now - last.time)
    }

    private func list(_ item: CFDictionary) -> [Int64] {
        guard library.format(item) & 0xff == Self.listFormat else { return [] }
        // Places that are not used hold the lowest number there is.
        return (0..<Self.listPlaces).map { library.listNumber(item, $0) }.filter { $0 >= 0 }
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
    let group: Text, channel: Text, unit: Text, stateCount: Count, stateName: StateText, stateTime: Number, number: Number
    let format: Count, listNumber: Number

    init?() {
        guard let handle = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW) else { return nil }
        func find<Function>(_ name: String) -> Function? {
            dlsym(handle, "IOReport\(name)").map { unsafeBitCast($0, to: Function.self) }
        }
        guard let copy: Copy = find("CopyChannelsInGroup"), let merge: Merge = find("MergeChannels"),
              let subscribe: Subscribe = find("CreateSubscription"), let sample: Sample = find("CreateSamples"),
              let delta: Delta = find("CreateSamplesDelta"), let group: Text = find("ChannelGetGroup"),
              let channel: Text = find("ChannelGetChannelName"), let unit: Text = find("ChannelGetUnitLabel"), let stateCount: Count = find("StateGetCount"),
              let stateName: StateText = find("StateGetNameForIndex"),
              let stateTime: Number = find("StateGetResidency"), let number: Number = find("SimpleGetIntegerValue"),
              let format: Count = find("ChannelGetFormat"), let listNumber: Number = find("ArrayGetValueAtIndex")
        else { return nil }
        (self.copy, self.merge, self.subscribe, self.sample, self.delta) = (copy, merge, subscribe, sample, delta)
        (self.group, self.channel, self.unit, self.stateCount) = (group, channel, unit, stateCount)
        (self.stateName, self.stateTime, self.number) = (stateName, stateTime, number)
        (self.format, self.listNumber) = (format, listNumber)
    }
}
