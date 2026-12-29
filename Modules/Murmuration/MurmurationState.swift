import Foundation

/// How the picture gets to the goggles.
enum MurmurationConnection: String, CaseIterable, Sendable {
    case automatic, cable, wifi

    var title: String {
        switch self {
        case .automatic: "Automatic"
        case .cable: "USB"
        case .wifi: "Wi-Fi"
        }
    }

    var arguments: [String] {
        switch self {
        case .automatic: []
        case .cable: ["--cable"]
        case .wifi: ["--wifi"]
        }
    }
}

/// What Goggles Mirror's program does right now.
enum MurmurationState: Equatable, Sendable {
    case off
    case starting
    case looking
    /// The goggles with this name show a code, which the user has to type.
    case code(String)
    /// `rate`: pictures a second, once it is known.
    case showing(MurmurationConnection, rate: Int?)
    case failed(String)
    /// More goggles than one: the user has to choose one of these names.
    case several([String])

    var isRunning: Bool {
        switch self {
        case .off, .failed, .several: false
        case .starting, .looking, .code, .showing: true
        }
    }

    /// The Mac's screen is visible in the goggles.
    var isShowing: Bool {
        if case .showing = self { true } else { false }
    }

    var text: String {
        switch self {
        case .off: "Off"
        case .starting: "Starting…"
        case .looking: "Searching…"
        case .code: "Pairing code required"
        case .showing(let way, nil): "Screen mirroring: \(way.title)"
        case .showing(let way, let rate?): "Screen mirroring: \(way.title), \(rate) fps"
        case .failed(let why): why
        case .several: "Multiple goggles found. Selection required"
        }
    }

    /// After a line that the program wrote: a word, and after a tab what belongs to it. Unknown words change nothing.
    func after(_ line: String) -> MurmurationState {
        let words = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let rest = words.count > 1 ? words[1] : ""
        switch words.first {
        case "looking": return .looking
        case "code": return .code(rest)
        case "showing": return MurmurationConnection(rawValue: rest).map { .showing($0, rate: nil) } ?? self
        case "rate":
            guard case .showing(let way, _) = self, let rate = Int(rest) else { return self }
            return .showing(way, rate: rate)
        case "ended": return .off
        case "several": return .several(rest.split(separator: "\t").map(String.init))
        case "failed": return .failed(rest)
        default: return self
        }
    }

    /// The program is gone. It has said why, unless it broke.
    func afterEnd() -> MurmurationState {
        isRunning ? .failed("Screen mirroring interrupted") : self
    }
}

/// A screen of this Mac. `number` is macOS' number of today, `id` stays the same.
struct MurmurationScreen: Equatable, Identifiable, Sendable {
    let number: UInt32
    let id: String
    let name: String
}

/// What the user chose, kept over a restart.
struct MurmurationChoices: Equatable {
    var connection = MurmurationConnection.automatic
    /// A screen's id; nil: the main screen.
    var screen: String?
    /// Goggles by name; nil: the ones that are there.
    var goggles: String?

    private static let connectionKey = "murmuration.connection"
    private static let screenKey = "murmuration.screen"
    private static let gogglesKey = "murmuration.goggles"

    static func load(from defaults: UserDefaults) -> MurmurationChoices {
        MurmurationChoices(
            connection: defaults.string(forKey: connectionKey).flatMap(MurmurationConnection.init) ?? .automatic,
            screen: defaults.string(forKey: screenKey),
            goggles: defaults.string(forKey: gogglesKey)
        )
    }

    func save(to defaults: UserDefaults) {
        defaults.set(connection.rawValue, forKey: Self.connectionKey)
        defaults.set(screen, forKey: Self.screenKey)
        defaults.set(goggles, forKey: Self.gogglesKey)
    }

    /// nil: the chosen screen is not connected. Another one is never shown in its place.
    func arguments(screens: [MurmurationScreen]) -> [String]? {
        let all = ["--app"] + connection.arguments + (goggles.map { ["--name", $0] } ?? [])
        guard let screen else { return all }
        guard let found = screens.first(where: { $0.id == screen }) else { return nil }
        return all + ["--screen", String(found.number)]
    }
}
