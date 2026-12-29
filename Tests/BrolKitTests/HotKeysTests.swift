@testable import BrolKit
import Carbon.HIToolbox
import Testing

@MainActor
struct HotKeysTests {
    /// Sent to this process only, as macOS does when a registered shortcut is pressed.
    private func press(_ keys: HotKeys) throws {
        var event: EventRef?
        #expect(CreateEvent(nil, OSType(kEventClassKeyboard), UInt32(kEventHotKeyPressed), 0, EventAttributes(kEventAttributeNone), &event) == noErr)
        let made = try #require(event)
        defer { ReleaseEvent(made) }
        var id = keys.id
        SetEventParameter(made, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(made, GetApplicationEventTarget())
    }

    /// Mic Mute and Dark Mode each have their own.
    @Test func eachModuleHearsOnlyItsShortcut() throws {
        let first = HotKeys(), second = HotKeys()
        defer {
            first.unregister()
            second.unregister()
        }
        var heard: [String] = []
        let modifiers = HotKeySpec.control | HotKeySpec.option | HotKeySpec.shift | HotKeySpec.command
        try first.register(HotKeySpec(keyCode: 103, modifiers: modifiers)) { _, _ in heard.append("first") }
        try second.register(HotKeySpec(keyCode: 111, modifiers: modifiers)) { _, _ in heard.append("second") }
        try press(first)
        try press(second)
        #expect(heard == ["first", "second"])
        second.unregister()
        try press(second)
        try press(first)
        #expect(heard == ["first", "second", "first"])
    }
}
