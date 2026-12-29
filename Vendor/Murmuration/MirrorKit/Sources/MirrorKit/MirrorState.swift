/// How the picture gets to the goggles.
public enum Connection: String, CaseIterable, Sendable {
    case automatic, cable, wifi

    public var title: String {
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

public enum MirrorState: Equatable, Sendable {
    case off
    case starting
    case looking
    /// The goggles with this name show a code, which the user has to type.
    case code(String)
    /// `rate`: pictures a second, once it is known.
    case showing(Connection, rate: Int?)
    case failed(String)
    /// The goggles are not ready. That may be over by now: it is looked at again.
    case away(String)
    /// More goggles than one: the user has to choose one of these names.
    case several([String])

    public var isRunning: Bool {
        switch self {
        case .off, .failed, .away, .several: false
        case .starting, .looking, .code, .showing: true
        }
    }

    /// The Mac's screen is visible in the goggles.
    public var isShowing: Bool {
        if case .showing = self { true } else { false }
    }

    public var text: String {
        switch self {
        case .off: "Off"
        case .starting: "Starting…"
        case .looking: "Searching…"
        case .code: "Pairing code required"
        case .showing(let way, nil): "Screen mirroring: \(way.title)"
        case .showing(let way, let rate?): "Screen mirroring: \(way.title), \(rate) fps"
        case .failed(let why), .away(let why): why
        case .several: "Multiple goggles found. Selection required"
        }
    }

    /// After a line that tg-mirror wrote (`os/mirror/src/tell.rs`). A line of a newer version changes nothing.
    func after(_ line: String) -> MirrorState {
        let words = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        let rest = words.count > 1 ? words[1] : ""
        switch words.first {
        case "looking": return .looking
        case "code": return .code(rest)
        case "showing": return Connection(rawValue: rest).map { .showing($0, rate: nil) } ?? self
        case "rate":
            guard case .showing(let way, _) = self, let rate = Int(rest) else { return self }
            return .showing(way, rate: rate)
        case "ended": return .off
        case "several": return .several(rest.split(separator: "\t").map(String.init))
        case "failed": return .failed(rest)
        case "away": return .away(rest)
        default: return self
        }
    }

    /// After tg-mirror is gone. It has said why, unless it broke.
    func afterEnd() -> MirrorState {
        isRunning ? .failed("Screen mirroring interrupted") : self
    }
}
