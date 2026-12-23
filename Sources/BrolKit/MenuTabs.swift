/// Which module's actions the menu shows.
public enum MenuTabs {
    public static let key = "menu.selectedModule"

    /// The remembered module while it still has a tab, otherwise the first one.
    public static func selected(among ids: [String], remembered: String?) -> String? {
        guard let remembered, ids.contains(remembered) else { return ids.first }
        return remembered
    }
}
