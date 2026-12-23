/// A global shortcut as Carbon takes it: a virtual key code and Carbon modifier bits.
struct HotKeySpec: Equatable, Sendable {
    static let command: UInt32 = 256
    static let shift: UInt32 = 512
    static let option: UInt32 = 2048
    static let control: UInt32 = 4096

    /// The shortcuts Muteem had on this Mac: ⌃M and ⌃⌥`.
    static let defaultToggle = HotKeySpec(keyCode: 46, modifiers: control)
    static let defaultPushToTalk = HotKeySpec(keyCode: 50, modifiers: control | option)

    let keyCode: UInt32
    let modifiers: UInt32

    init(keyCode: UInt32, modifiers: UInt32) {
        self.keyCode = keyCode
        self.modifiers = modifiers
    }

    /// From a stored `{keyCode, modifiers}` dictionary. A shortcut without a modifier would swallow a plain key.
    init?(stored: [String: Any]) {
        func number(_ key: String) -> UInt32? {
            if let value = stored[key] as? Int { return UInt32(exactly: value) }
            return (stored[key] as? String).flatMap { UInt32($0) }
        }
        let allowed = Self.command | Self.shift | Self.option | Self.control
        guard let keyCode = number("keyCode"), keyCode < 128,
              let modifiers = number("modifiers"), modifiers != 0, modifiers & ~allowed == 0
        else { return nil }
        self.init(keyCode: keyCode, modifiers: modifiers)
    }

    /// A key press as AppKit reports it (`NSEvent.ModifierFlags.rawValue`). nil without ⌘, ⌥ or ⌃:
    /// Shift alone would swallow ordinary typing.
    init?(recordedKeyCode: UInt32, cocoaModifiers: UInt) {
        let bits: [(UInt, UInt32)] = [
            (1 << 20, Self.command), (1 << 19, Self.option), (1 << 18, Self.control), (1 << 17, Self.shift),
        ]
        let modifiers = bits.filter { cocoaModifiers & $0.0 != 0 }.reduce(0) { $0 | $1.1 }
        guard recordedKeyCode < 128, modifiers & (Self.command | Self.option | Self.control) != 0 else { return nil }
        self.init(keyCode: recordedKeyCode, modifiers: modifiers)
    }

    /// The form `init(stored:)` reads.
    var stored: [String: Int] {
        ["keyCode": Int(keyCode), "modifiers": Int(modifiers)]
    }

    var label: String {
        let symbols = [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + keyName
    }

    /// The key's character on a US layout.
    private var keyName: String {
        let names: [UInt32: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
            37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
            9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z", 10: "§", 50: "`", 49: "Space",
            29: "0", 18: "1", 19: "2", 20: "3", 21: "4", 23: "5", 22: "6", 26: "7", 28: "8", 25: "9",
            122: "F1", 120: "F2", 99: "F3", 118: "F4", 96: "F5", 97: "F6", 98: "F7", 100: "F8",
            101: "F9", 109: "F10", 103: "F11", 111: "F12"
        ]
        return names[keyCode] ?? "key \(keyCode)"
    }
}
