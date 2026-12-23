import AppKit
import BrolKit
import SwiftUI

/// Maccy's five settings panes, the same views its own settings window holds.
enum MaccySettingsPanes {
    static func all() -> [(title: String, controller: NSViewController)] {
        [
            pane("GeneralSettings", GeneralSettingsPane()),
            pane("StorageSettings", StorageSettingsPane()),
            pane("AppearanceSettings", AppearanceSettingsPane()),
            pane("IgnoreSettings", IgnoreSettingsPane()),
            pane("AdvancedSettings", AdvancedSettingsPane()),
        ]
    }

    private static func pane(_ table: String, _ view: some View) -> (title: String, controller: NSViewController) {
        let scrolled = ScrollView { view.padding(.vertical, 12).frame(maxWidth: .infinity) }
        return (NSLocalizedString("Title", tableName: table, comment: ""), SettingsControllers.hosting(scrolled))
    }
}
