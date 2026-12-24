import Foundation

/// Something that can be deleted to free space. Brol only proposes it.
struct CleanupItem: Identifiable, Equatable, Sendable {
    enum Kind: Int, CaseIterable, Sendable {
        case snapshot, build, worktree, cache
    }

    let kind: Kind
    /// The folder, or the date of a snapshot.
    let path: String
    /// Only these parts of the folder are deleted; empty: all of it.
    var parts: [String] = []
    /// The main checkout a worktree belongs to.
    var repository = ""
    var bytes: Int64?
    var changed: Date?
    var note = ""
    /// Why it cannot be deleted now.
    var blocked: String?

    var id: String { "\(kind.rawValue):\(path)" }
    var targets: [String] { parts.isEmpty ? [path] : parts.map { "\(path)/\($0)" } }
}

extension [CleanupItem] {
    /// What deleting them frees, without counting a build folder again inside its worktree.
    var freedBytes: Int64 {
        let worktrees = filter { $0.kind == .worktree }.map { $0.path + "/" }
        return filter { item in item.kind != .build || !worktrees.contains { item.path.hasPrefix($0) } }
            .reduce(0) { $0 + ($1.bytes ?? 0) }
    }
}

enum DiskSpace {
    /// Below this Brol says so. Syncthing, for one, stops at 10 %.
    static let lowPercent = 15.0
    /// Space goes up and down a little: only above this does a new shortage count as new.
    static let recoveredPercent = 17.0
    static let reminder: TimeInterval = 24 * 3600

    struct State: Equatable, Sendable {
        let free: Int64
        let total: Int64
        var percent: Double { total > 0 ? 100 * Double(free) / Double(total) : 100 }
        var isLow: Bool { percent < DiskSpace.lowPercent }
    }

    static func current() throws -> State {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        // What is really free, as tools see it, without what macOS might purge.
        let values = try home.resourceValues(forKeys: [.volumeAvailableCapacityKey, .volumeTotalCapacityKey])
        return State(free: Int64(values.volumeAvailableCapacity ?? 0), total: Int64(values.volumeTotalCapacity ?? 0))
    }

    /// Whether to tell the user, and what to remember as the time they were told.
    static func alert(_ state: State, told: Date?, now: Date) -> (tell: Bool, told: Date?) {
        if state.percent >= recoveredPercent { return (false, nil) }
        guard state.isLow else { return (false, told) }
        return (told.map { now.timeIntervalSince($0) >= reminder } ?? true, told)
    }
}
