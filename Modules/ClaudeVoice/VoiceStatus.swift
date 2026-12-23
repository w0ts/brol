/// What the Claude voice switch shows, from the facts the files and the microphone give.
struct VoiceStatus: Equatable {
    struct Icon: Equatable {
        let muted: Bool
        let red: Bool
    }

    let manualMute: Bool
    let callApp: String?
    let missedSession: String?
    let flashRed: Bool

    private var muted: Bool { manualMute || callApp != nil }

    /// nil while there is nothing to show: the shell keeps its own icon.
    var icon: Icon? {
        guard muted || missedSession != nil || flashRed else { return nil }
        return Icon(muted: muted, red: flashRed)
    }

    var title: String {
        if manualMute { return "Claude voice: muted" }
        if let callApp { return "Claude voice: muted, in a call (\(callApp))" }
        return "Claude voice: on"
    }
}
