import Foundation

/// The modifier keys of a shortcut.
struct KeyModifiers: OptionSet, Codable, Hashable, Sendable {
    let rawValue: Int

    static let control = KeyModifiers(rawValue: 1)
    static let option = KeyModifiers(rawValue: 2)
    static let shift = KeyModifiers(rawValue: 4)
    static let command = KeyModifiers(rawValue: 8)
    static let function = KeyModifiers(rawValue: 16)
}

/// The key press a gesture sends: a virtual key code and its modifiers.
struct KeyShortcut: Codable, Equatable, Sendable {
    let keyCode: UInt16
    let modifiers: KeyModifiers

    init(keyCode: UInt16, modifiers: KeyModifiers) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// From a key press as AppKit reports it (`NSEvent.ModifierFlags.rawValue`). The function flag is left
    /// out: arrows and F keys carry it without the user pressing Fn.
    init(keyCode: UInt16, cocoaModifiers: UInt) {
        let bits: [(UInt, KeyModifiers)] = [
            (1 << 20, .command), (1 << 19, .option), (1 << 18, .control), (1 << 17, .shift),
        ]
        self.init(
            keyCode: keyCode,
            modifiers: bits.filter { cocoaModifiers & $0.0 != 0 }.reduce(into: []) { $0.insert($1.1) }
        )
    }

    var label: String {
        let symbols: [(KeyModifiers, String)] = [
            (.function, "fn "), (.control, "⌃"), (.option, "⌥"), (.shift, "⇧"), (.command, "⌘"),
        ]
        return symbols.filter { modifiers.contains($0.0) }.map(\.1).joined() + keyName
    }

    /// The key's character on a US layout.
    private var keyName: String {
        Self.names[keyCode] ?? "key \(keyCode)"
    }

    private static let names: [UInt16: String] = [
        0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
        37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
        9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z", 10: "§", 50: "`", 24: "=", 27: "-", 30: "]", 33: "[",
        39: "'", 41: ";", 42: "\\", 43: ",", 44: "/", 47: ".",
        29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
        36: "↩", 48: "⇥", 49: "Space", 51: "⌫", 53: "⎋", 76: "⌤", 117: "⌦",
        115: "↖", 119: "↘", 116: "⇞", 121: "⇟", 123: "←", 124: "→", 125: "↓", 126: "↑",
        122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
        101: "F9", 109: "F10", 103: "F11", 111: "F12",
    ]
}

/// A drawn shape and what it does.
struct Gesture: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let name: String
    /// One or more sample drawings of the shape; any of them may match.
    let templates: [[GesturePoint]]
    let action: GestureAction?
    let isEnabled: Bool

    init(
        id: UUID = UUID(), name: String, templates: [[GesturePoint]], action: GestureAction? = nil,
        isEnabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.templates = templates
        self.action = action
        self.isEnabled = isEnabled
    }

    func renamed(_ name: String) -> Gesture {
        Gesture(id: id, name: name, templates: templates, action: action, isEnabled: isEnabled)
    }

    func doing(_ action: GestureAction?) -> Gesture {
        Gesture(id: id, name: name, templates: templates, action: action, isEnabled: isEnabled)
    }

    func drawn(_ points: [GesturePoint]) -> Gesture {
        Gesture(id: id, name: name, templates: [points], action: action, isEnabled: isEnabled)
    }

    func enabled(_ isEnabled: Bool) -> Gesture {
        Gesture(id: id, name: name, templates: templates, action: action, isEnabled: isEnabled)
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, templates, action, isEnabled
        /// What was saved when a gesture could only send a shortcut.
        case shortcut
    }

    init(from decoder: any Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        let action = try values.decodeIfPresent(GestureAction.self, forKey: .action)
        let shortcut = try values.decodeIfPresent(KeyShortcut.self, forKey: .shortcut)
        self.init(
            id: try values.decode(UUID.self, forKey: .id), name: try values.decode(String.self, forKey: .name),
            templates: try values.decode([[GesturePoint]].self, forKey: .templates),
            action: action ?? shortcut.map(GestureAction.keys),
            isEnabled: try values.decode(Bool.self, forKey: .isEnabled)
        )
    }

    func encode(to encoder: any Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(templates, forKey: .templates)
        try values.encodeIfPresent(action, forKey: .action)
        try values.encode(isEnabled, forKey: .isEnabled)
    }
}

struct GestureSettings: Codable, Equatable, Sendable {
    let gestures: [Gesture]
    let exclusions: [ExclusionRule]

    init(gestures: [Gesture] = [], exclusions: [ExclusionRule] = []) {
        self.gestures = gestures
        self.exclusions = exclusions
    }

    func with(gestures: [Gesture]) -> GestureSettings {
        GestureSettings(gestures: gestures, exclusions: exclusions)
    }

    func with(exclusions: [ExclusionRule]) -> GestureSettings {
        GestureSettings(gestures: gestures, exclusions: exclusions)
    }
}

enum GestureStorage {
    static let key = "gestures.settings"

    static func load(from defaults: UserDefaults) -> GestureSettings {
        guard let data = defaults.data(forKey: key) else { return GestureSettings() }
        do {
            return try JSONDecoder().decode(GestureSettings.self, from: data)
        } catch {
            NSLog("Brol Gestures: the saved gestures cannot be read: %@", error.localizedDescription)
            return GestureSettings()
        }
    }

    static func save(_ settings: GestureSettings, to defaults: UserDefaults) {
        do {
            defaults.set(try JSONEncoder().encode(settings), forKey: key)
        } catch {
            NSLog("Brol Gestures: the gestures cannot be saved: %@", error.localizedDescription)
        }
    }
}
