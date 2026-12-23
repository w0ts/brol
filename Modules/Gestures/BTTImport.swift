import Foundation

/// One drawn gesture as BetterTouchTool stores it.
struct BTTRow: Sendable {
    let name: String
    let templates: [[GesturePoint]]
    /// Key codes joined by commas, modifiers first; "-1" for none.
    let shortcut: String?
    /// BetterTouchTool's own action number, -1 for a shortcut.
    let action: Int
    let isEnabled: Bool
    let isAppSpecific: Bool
    let isPresetActive: Bool
}

struct BTTReport: Equatable, Sendable {
    let gestures: [Gesture]
    /// One line for each gesture left behind.
    let skipped: [String]
}

enum BTTImport {
    private static let modifierKeys: [UInt16: KeyModifiers] = [
        54: .command, 55: .command, 56: .shift, 60: .shift, 58: .option, 61: .option,
        59: .control, 62: .control, 63: .function,
    ]

    /// From BetterTouchTool's action reference; only used to say what was not imported.
    private static let actionNames = [
        19: "Maximize Window Left", 20: "Maximize Window Right", 21: "Maximize Window", 22: "Mute",
        23: "Play/Pause", 24: "Volume Up", 25: "Volume Down", 26: "Previous Track", 27: "Next Track",
    ]

    /// Exactly one key besides the modifiers.
    static func shortcut(from stored: String?) -> KeyShortcut? {
        guard let stored else { return nil }
        let parts = stored.split(separator: ",").map { UInt16($0.trimmingCharacters(in: .whitespaces)) }
        let codes = parts.compactMap { $0 }
        guard codes.count == parts.count else { return nil }
        let keys = codes.filter { modifierKeys[$0] == nil }
        guard keys.count == 1, let key = keys.first, key < 128 else { return nil }
        let modifiers = codes.compactMap { modifierKeys[$0] }.reduce(into: KeyModifiers()) { $0.formUnion($1) }
        return KeyShortcut(keyCode: key, modifiers: modifiers)
    }

    static func convert(_ rows: [BTTRow]) -> BTTReport {
        var gestures: [Gesture] = []
        var skipped: [String] = []
        for row in rows {
            if row.isAppSpecific {
                skipped.append("\(row.name): set for one app only")
            } else if row.templates.isEmpty {
                skipped.append("\(row.name): the drawing cannot be read")
            } else if let keys = shortcut(from: row.shortcut) {
                gestures.append(Gesture(
                    name: row.name, templates: row.templates, shortcut: keys,
                    isEnabled: row.isEnabled && row.isPresetActive
                ))
            } else {
                let action = actionNames[row.action] ?? "its action (\(row.action))"
                skipped.append("\(row.name): \(action) is not a keyboard shortcut")
            }
        }
        return BTTReport(gestures: gestures, skipped: skipped)
    }

    /// Adds what is new; a gesture with the same name and shortcut is already there.
    static func merge(_ imported: [Gesture], into current: [Gesture]) -> [Gesture] {
        imported.reduce(current) { list, next in
            list.contains { $0.name == next.name && $0.shortcut == next.shortcut } ? list : list + [next]
        }
    }
}
