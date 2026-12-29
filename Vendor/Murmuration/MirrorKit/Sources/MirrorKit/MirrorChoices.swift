import Foundation

/// What the user chose, kept over a restart.
public struct MirrorChoices {
    private let defaults: UserDefaults
    private static let connectionKey = "mirror.connection"
    private static let screenKey = "mirror.screen"
    private static let gogglesKey = "mirror.goggles"
    private static let takenKey = "mirror.taken-over"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    /// From an app that did this before, once: only what is not chosen here yet. There is no secret among it.
    public func takeOver(from app: String) {
        guard app != Bundle.main.bundleIdentifier, !defaults.bool(forKey: Self.takenKey) else { return }
        defaults.set(true, forKey: Self.takenKey)
        let old = defaults.persistentDomain(forName: app) ?? [:]
        for key in [Self.connectionKey, Self.screenKey, Self.gogglesKey] where defaults.object(forKey: key) == nil {
            if let value = old[key] as? String { defaults.set(value, forKey: key) }
        }
    }

    public var connection: Connection {
        get { defaults.string(forKey: Self.connectionKey).flatMap(Connection.init) ?? .automatic }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.connectionKey) }
    }

    /// A screen's own identifier, which stays the same. `nil`: the main one.
    public var screen: String? {
        get { defaults.string(forKey: Self.screenKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.screenKey) }
    }

    /// Goggles by name. `nil`: the ones that are there.
    public var goggles: String? {
        get { defaults.string(forKey: Self.gogglesKey) }
        nonmutating set { defaults.set(newValue, forKey: Self.gogglesKey) }
    }
}

/// A screen of this Mac.
public struct Screen: Equatable, Sendable {
    /// macOS' number of today.
    let number: UInt32
    let id: String
    let name: String
}

enum Launch {
    /// `nil` in `chosen`: the main screen. One that is not connected now is an error: another one is never shown in its place.
    static func arguments(_ connection: Connection, goggles: String? = nil, chosen: String?, screens: [Screen]) throws(MirrorError) -> [String] {
        var all = ["--app"] + connection.arguments + (goggles.map { ["--name", $0] } ?? [])
        if let chosen {
            guard let screen = screens.first(where: { $0.id == chosen }) else { throw .noScreen }
            all += ["--screen", String(screen.number)]
        }
        return all
    }

    /// tg-mirror takes this `adb` and no other one. Empty: there is none.
    static func environment(_ now: [String: String], adb: URL?) -> [String: String] {
        now.merging(["TG_MIRROR_ADB": adb?.path ?? ""]) { _, new in new }
    }
}

public enum MirrorError: Error, Equatable {
    case noScreen, notAllowed, noProgram

    var text: String {
        switch self {
        case .noScreen: "Selected screen not connected"
        case .notAllowed: "Screen recording permission missing"
        case .noProgram: "App incomplete. Reinstallation required"
        }
    }
}
