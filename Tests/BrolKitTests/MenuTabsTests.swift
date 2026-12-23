import Testing
@testable import BrolKit

@Suite struct MenuTabsTests {
    @Test func keepsTheRememberedModule() {
        #expect(MenuTabs.selected(among: ["MicMute", "Windows"], remembered: "Windows") == "Windows")
    }

    @Test func fallsBackToTheFirstTab() {
        #expect(MenuTabs.selected(among: ["MicMute", "Windows"], remembered: "Logitech") == "MicMute")
        #expect(MenuTabs.selected(among: ["MicMute"], remembered: nil) == "MicMute")
        #expect(MenuTabs.selected(among: [], remembered: "Windows") == nil)
    }
}
