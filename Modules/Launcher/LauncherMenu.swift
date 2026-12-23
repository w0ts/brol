import AppKit
import BrolKit

/// The launcher's section of Brol's menu.
@MainActor
enum LauncherMenu {
    static func items(for session: LauncherSession) -> [NSMenuItem] {
        let open = ActionItem("Open Launcher") { session.toggleLauncher() }
        return [open] + warnings(for: Preferences.trigger, session: session)
    }

    private static func warnings(for trigger: Trigger, session: LauncherSession) -> [NSMenuItem] {
        var items: [NSMenuItem] = []
        if trigger.usesCommandSpace, SpotlightShortcut.ownsCommandSpace {
            items.append(ActionItem("⚠︎ Spotlight still uses ⌘ Space: turn it off…") {
                NSWorkspace.shared.open(SpotlightShortcut.settingsURL)
            })
        }
        items += session.refusedKeys.map { ActionItem.note("⚠︎ \($0.title) is taken by another app") }
        if let problem = session.remapProblem {
            items.append(ActionItem.note("⚠︎ Caps Lock not remapped: \(problem)"))
        }
        return items
    }
}
