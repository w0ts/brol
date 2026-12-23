/// The two global shortcuts, and where each is stored.
enum MicShortcut: CaseIterable, Sendable {
    case toggle
    case pushToTalk

    var title: String {
        switch self {
        case .toggle: "Mute and unmute"
        case .pushToTalk: "Push-to-talk (hold)"
        }
    }

    var defaultsKey: String {
        switch self {
        case .toggle: "micmute.toggle"
        case .pushToTalk: "micmute.pushToTalk"
        }
    }

    var fallback: HotKeySpec {
        switch self {
        case .toggle: .defaultToggle
        case .pushToTalk: .defaultPushToTalk
        }
    }

    var other: MicShortcut {
        switch self {
        case .toggle: .pushToTalk
        case .pushToTalk: .toggle
        }
    }
}
