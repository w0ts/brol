import AppKit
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

    @Test @MainActor func onlyModulesWithSomethingToDoHaveATab() {
        #expect(!MenuTabs.hasActions([]))
        #expect(!MenuTabs.hasActions([ActionItem.note("No device found"), .separator()]))
        #expect(MenuTabs.hasActions([ActionItem.note("Keyboard: 80 %"), ActionItem("Backlight") {}]))
        let parent = NSMenuItem(title: "Rectangle", action: nil, keyEquivalent: "")
        parent.submenu = NSMenu()
        #expect(MenuTabs.hasActions([parent]))
    }

    @Test func manyTabsTakeTwoRows() {
        #expect(MenuTabs.rows([Int]()).isEmpty)
        #expect(MenuTabs.rows(Array(1...6)) == [[1, 2, 3, 4, 5, 6]])
        #expect(MenuTabs.rows(Array(1...7)) == [[1, 2, 3, 4], [5, 6, 7]])
        #expect(MenuTabs.rows(Array(1...10)).map(\.count) == [5, 5])
    }
}
