import Foundation
import Testing
@testable import Gestures

struct SettingsTests {
    @Test func gesturesAndExclusionsSurviveARoundTrip() {
        let suite = "GesturesTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        #expect(GestureStorage.load(from: defaults) == GestureSettings())
        let settings = GestureSettings(
            gestures: [Gesture(name: "a", templates: [stroke([(0, 0), (90, 0)])], action: .keys(KeyShortcut(keyCode: 13, modifiers: .command)))],
            exclusions: [ExclusionRule(appPath: "/A.app", titleContains: "t")]
        )
        GestureStorage.save(settings, to: defaults)
        #expect(GestureStorage.load(from: defaults) == settings)
    }

    @Test func shortcutsReadAsSymbols() {
        #expect(KeyShortcut(keyCode: 123, modifiers: [.control, .option, .command]).label == "⌃⌥⌘←")
        #expect(KeyShortcut(keyCode: 13, modifiers: .command).label == "⌘W")
        #expect(KeyShortcut(keyCode: 36, modifiers: []).label == "↩")
    }

    @Test func recordedCocoaModifiersBecomeShortcutModifiers() {
        #expect(KeyShortcut(keyCode: 12, cocoaModifiers: (1 << 20) | (1 << 17)).label == "⇧⌘Q")
        // Arrow keys carry the numeric pad and function flags, which are not part of the shortcut.
        #expect(KeyShortcut(keyCode: 126, cocoaModifiers: (1 << 23) | (1 << 21)).label == "↑")
    }
}
