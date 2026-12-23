import Foundation

/// KeyboardShortcuts only reads and writes the standard defaults, so Maccy's four shortcuts are mirrored: from
/// Maccy's preferences when the module starts, and back when one is changed in the settings.
nonisolated enum ShortcutMirror {
    static let names = ["popup", "pin", "delete", "togglePreview"]

    static func copy(from source: UserDefaults, to target: UserDefaults) {
        for key in names.map({ "KeyboardShortcuts_\($0)" }) {
            if let value = source.object(forKey: key) { target.set(value, forKey: key) }
        }
    }
}
