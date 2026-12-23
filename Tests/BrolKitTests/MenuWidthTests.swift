import AppKit
import Testing
@testable import BrolKit

@MainActor
@Suite struct MenuWidthTests {
    private let long = ActionItem("Claude Usage: use the account with the longest name") {}

    @Test func aMenuOpenedOnAShortTabHasRoomForTheLongestTitle() {
        let menu = NSMenu()
        let modules = NSMenuItem(title: "Modules", action: nil, keyEquivalent: "")
        menu.addItem(modules)
        let before = menu.size.width
        modules.attributedTitle = MenuWidth.reserving(MenuWidth.widest(of: [long]), after: modules.title)
        let reserved = menu.size.width
        menu.addItem(long)

        #expect(reserved > before)
        #expect(menu.size.width <= reserved)
    }

    @Test func itemsWithAViewDoNotCount() {
        let custom = NSMenuItem(title: "A title that is never drawn", action: nil, keyEquivalent: "")
        custom.view = NSView()

        #expect(MenuWidth.widest(of: [custom]) == 0)
        #expect(MenuWidth.widest(of: []) == 0)
    }
}
