# Trying Brol for the first time

Nothing here has been run yet: tests and builds only.

## Before

1. Back up Maccy's history:
   `~/Library/Containers/org.p0deje.Maccy/Data/Library/Application Support/Maccy/` (all `Storage.sqlite*` files).
2. In BetterTouchTool, untick the three-finger tap → middle click trigger.
3. Turn off "launch at login" in Rectangle, Maccy, Caps Canaveral, Claude Voice and My Widgets.

## Start

4. Open Brol, then switch modules on one at a time under **Modules** (or in **Preferences…**). If the old app is running,
   Brol asks and quits it.
5. Grant what macOS asks for: control of the Mac (on macOS 27.3: System Settings → Privacy & Security → System & App Protection Override → + Brol → OK on all five rows); access to Maccy's data; microphone and speech recognition
   (Claude Voice replies).

## Check

| Module | Try |
|---|---|
| Mic Mute | ⌘§ in a Teams call mutes and unmutes; while muted, hold ⌘§ to talk. Ask the others if they hear you. |
| Launcher | Caps Lock, type an app name, Return. Switch the module off: Caps Lock works normally again. |
| Claude Voice | A spoken alert; the Control Center toggle; a voice reply. |
| Widgets | Add the Brol widgets (placed My Widgets ones do not move over). |
| Windows | Your Rectangle shortcuts and edge snapping. |
| Clipboard | Your history is there; paste an old item; copy from the password manager: it must not be kept. |
| Backups | The menu shows sync, Time Machine and servers; a notification for a problem; Back Up Now starts a sync. |
| Cleanup | The menu shows the free space; Clean Up… lists what can go. Nothing is ticked, and a running project cannot be. |
| Dark Mode | ⌃⌥⌘T three times: light, dark, auto, with the name of the mode on the screen. |
| Middle Click | Three-finger tap on a link opens one new tab; a three-finger swipe does not click. |

## Preferences

Menu → **Preferences…** (⌘,). Check: the window comes to the front; ⌘C/⌘V work in a text field (Widgets,
Clipboard ignore list); each pane fits (Windows has four tabs, Clipboard five); switching a module off and on
in its pane; recording a Mic Mute shortcut (Esc cancels), and that the new one works and survives a restart;
⌘, in the clipboard popup opens the Clipboard pane; Open at Login is now under General.

With Windows on, check ⌘§, Caps Lock and the clipboard key still work.

## Going back

Switch the module off and open the old app. Both use the same settings (Mic Mute and Middle Click keep theirs
in Brol: they have no old app to share with).
