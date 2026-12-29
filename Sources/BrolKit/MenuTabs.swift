import AppKit

/// Which module's actions the menu shows.
public enum MenuTabs {
    public static let key = "menu.selectedModule"

    /// The remembered module while it still has a tab, otherwise the first one.
    public static func selected(among ids: [String], remembered: String?) -> String? {
        guard let remembered, ids.contains(remembered) else { return ids.first }
        return remembered
    }

    /// A module gets a tab only for something to do: what it only tells is in Preferences.
    @MainActor
    public static func hasActions(_ items: [NSMenuItem]) -> Bool {
        items.contains { $0.action != nil || $0.hasSubmenu || $0.view != nil }
    }

    private static let longestRow = 6

    /// One row while the icons fit comfortably, otherwise two, the first at least as long as the second.
    public static func rows<Tab>(_ tabs: [Tab]) -> [[Tab]] {
        guard tabs.count > longestRow else { return tabs.isEmpty ? [] : [tabs] }
        let half = (tabs.count + 1) / 2
        return [Array(tabs.prefix(half)), Array(tabs.dropFirst(half))]
    }
}
