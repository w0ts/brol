@testable import DarkMode
import Testing

struct AppearanceModeTests {
    @Test func theShortcutGoesRound() {
        #expect(AppearanceMode.light.next == .dark)
        #expect(AppearanceMode.dark.next == .auto)
        #expect(AppearanceMode.auto.next == .light)
    }

    /// By night Auto is dark, and still Auto.
    @Test func autoIsNotWhatItLooksLike() {
        #expect(AppearanceMode(isDark: true, isAutomatic: true) == .auto)
        #expect(AppearanceMode(isDark: false, isAutomatic: true) == .auto)
        #expect(AppearanceMode(isDark: true, isAutomatic: false) == .dark)
        #expect(AppearanceMode(isDark: false, isAutomatic: false) == .light)
    }

    @Test @MainActor func theShortcutIsNightfalls() {
        #expect(DarkModeModule.shortcut.label == "⌃⌥⌘T")
    }

    /// Only looks: nothing is switched.
    @Test @MainActor func thisMacOSHasTheSwitch() {
        #expect(SystemAppearance() != nil)
    }
}
