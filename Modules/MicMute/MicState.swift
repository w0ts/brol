/// What is kept across runs.
struct MicState: Codable, Equatable, Sendable {
    /// The user wants the mic muted (push-to-talk opens it without changing this).
    var muted = false
    /// Per device UID, the control we changed with the value it had before.
    var saved: [String: DeviceLevel] = [:]

    func with(muted: Bool) -> MicState {
        MicState(muted: muted, saved: saved)
    }

    func with(saved: [String: DeviceLevel]) -> MicState {
        MicState(muted: muted, saved: saved)
    }
}

protocol MicStateStore {
    func load() -> MicState
    func save(_ state: MicState)
}

/// What the icon and the menu show.
enum MicStatus: Equatable, Sendable {
    case live
    case muted
    /// Push-to-talk is held.
    case talking
    /// Muted by us, except these devices, which refused.
    case partlyMuted([String])
    /// The default input is silent, but not because of Brol.
    case mutedElsewhere
}
