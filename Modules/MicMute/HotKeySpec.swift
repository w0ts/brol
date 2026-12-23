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

    var label: String {
        let symbols = [(Self.control, "⌃"), (Self.option, "⌥"), (Self.shift, "⇧"), (Self.command, "⌘")]
        return symbols.filter { modifiers & $0.0 != 0 }.map(\.1).joined() + keyName
    }

    /// The key's character on a US layout.
    private var keyName: String {
        let names: [UInt32: String] = [
            0: "A", 11: "B", 8: "C", 2: "D", 14: "E", 3: "F", 5: "G", 4: "H", 34: "I", 38: "J", 40: "K",
            37: "L", 46: "M", 45: "N", 31: "O", 35: "P", 12: "Q", 15: "R", 1: "S", 17: "T", 32: "U",
            9: "V", 13: "W", 7: "X", 16: "Y", 6: "Z", 10: "§", 50: "`", 49: "Space"
        ]
        return names[keyCode] ?? "key \(keyCode)"
    }
}
