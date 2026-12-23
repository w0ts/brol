import Foundation
import Synchronization

/// What Maccy's sources are patched to use instead of the standard defaults and their own store path. Both are
/// latched into static properties on first use, so the location is set once per run, and there is no default:
/// nothing can reach the user's files without `configure`.
nonisolated enum MaccyData {
    private static let configured = Mutex<MaccyLocation?>(nil)

    static func configure(_ location: MaccyLocation) {
        configured.withLock { current in
            precondition(current == nil || current == location, "the clipboard data location cannot change")
            current = location
        }
    }

    static var location: MaccyLocation {
        guard let location = configured.withLock({ $0 }) else {
            preconditionFailure("MaccyData was used before configure")
        }
        return location
    }

    static var preferences: UserDefaults {
        guard let suite = UserDefaults(suiteName: location.preferencesSuiteName) else {
            preconditionFailure("no preferences suite at the configured location")
        }
        return suite
    }

    static var storeURL: URL { location.store }
}
