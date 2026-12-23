import AppKit
import BrolKit

/// The launcher's section of Brol's menu.
@MainActor
enum LauncherMenu {
    static func items(for session: LauncherSession) -> [NSMenuItem] {
        let trigger = Preferences.trigger
        let open = ActionItem("Open Launcher") { session.toggleLauncher() }
        let triggers = Trigger.allCases.map { option in
            ActionItem(option.title, state: option == trigger) {
                Preferences.trigger = option
                session.registerHotKeys()
            }
        }
        let submenu = NSMenu()
        triggers.forEach(submenu.addItem)
        let openWith = NSMenuItem(title: "Open With", action: nil, keyEquivalent: "")
        openWith.submenu = submenu
        let fast = ActionItem("Fast Mode: Hold Caps Lock, Type, Let Go", state: Preferences.fastMode) {
            Preferences.fastMode.toggle()
        }
        let forget = ActionItem("Forget Learned Picks (\(session.memory.picks.count))…") { session.forgetPicks() }
        return [open, openWith] + warnings(for: trigger, session: session) + [fast, forget]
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
