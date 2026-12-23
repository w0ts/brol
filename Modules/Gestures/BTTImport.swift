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

    /// BetterTouchTool's action numbers, from its action reference.
    private static let actions: [Int: GestureAction] = [
        21: .window(.maximize), 23: .media(.playPause), 26: .media(.previousTrack), 27: .media(.nextTrack),
    ]

    /// Only used to say what was not imported.
    private static let otherNames = [
        19: "Maximize Window Left", 20: "Maximize Window Right", 22: "Mute", 24: "Volume Up", 25: "Volume Down",
    ]

    /// Up, then right: what Maximize is drawn as when its own shape is taken.
    private static let corner = (0...40).map { step in
        step <= 20 ? GesturePoint(x: 0, y: Double(20 - step) * 10) : GesturePoint(x: Double(step - 20) * 10, y: 0)
    }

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
            } else if let action = shortcut(from: row.shortcut).map(GestureAction.keys) ?? actions[row.action] {
                gestures.append(Gesture(
                    name: row.name, templates: row.templates, action: action,
                    isEnabled: row.isEnabled && row.isPresetActive
                ))
            } else {
                let other = otherNames[row.action] ?? "its action (\(row.action))"
                skipped.append("\(row.name): \(other) is not supported")
            }
        }
        return BTTReport(gestures: gestures, skipped: skipped)
    }

    /// Adds the gestures whose action nothing does yet, so a second import brings only what is missing.
    static func merge(_ imported: [Gesture], into current: [Gesture]) -> [Gesture] {
        let done = current.compactMap(\.action)
        let missing = imported.filter { next in next.action.map { !done.contains($0) } ?? false }
        // Maximize is placed last, to be compared with every other shape.
        let ordered = missing.filter { $0.action != .window(.maximize) } + missing.filter { $0.action == .window(.maximize) }
        return ordered.reduce(current) { list, next in
            if list.contains(where: { $0.name == next.name && $0.action == next.action }) { return list }
            return list + [distinct(next, from: list)]
        }
    }

    private static func distinct(_ gesture: Gesture, from others: [Gesture]) -> Gesture {
        guard gesture.action == .window(.maximize) else { return gesture }
        let recognizer = Recognizer(gestures: others)
        guard gesture.templates.contains(where: { recognizer.match($0) != nil }) else { return gesture }
        return gesture.drawn(corner).renamed("up then right")
    }
}
