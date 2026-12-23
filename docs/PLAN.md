# One menu bar app: plan (2026-12-23, for approval)

## What goes in

| Module | Source | How it gets in | Effort |
|---|---|---|---|
| Teams / mic mute | new | written in the new app | small |
| Caps Canaveral | w0ts/caps-canaveral | its repo exposes a Swift package, the new app uses it | small |
| Claude Voice | w0ts/claude-code-voice | same, plus its Control Center toggle | small to medium |
| My Widgets (Mac) | w0ts/MyWidgets | widget extension and settings window embedded; iOS and watch builds stay in its repo | medium |
| Rectangle | rxhanson/Rectangle (MIT) | fork its code into a module | medium to large |
| Maccy | p0deje/Maccy (MIT) | fork its code into a module, keep the clipboard history | medium to large |
| BetterTouchTool parts | new | 3-finger middle click, Cmd+L lock, key remaps, then drawn gestures | large, last |

The old repos stay releasable on their own.

## Shape

- Native Swift app, macOS 26, one menu bar icon.
- Modules are built in, each with an on/off switch. No separately loaded plugins.
- One set of permissions, one updater, one login item.
- A module and its standalone app must not run together (double hotkeys, double clipboard history).

## Code layout: submodules

- Every existing tool comes in as a git submodule of the new app's repo.
- Rectangle and Maccy: a w0ts fork each, with our patches on a branch on top of upstream. An upstream
  update is a rebase of that branch (conflicts possible).
- Own tools (Caps Canaveral, Claude Voice, My Widgets): submodules of their repos, each exposing
  what the app needs.

## Teams mute

- Preferred: the global shortcut sends Teams' own mute shortcut (Cmd+Shift+M) to Teams. It needs
  Accessibility permission, not Microsoft's third-party API approval.
- **Not verified:** that it works while Teams is in the background. Tested first, in a real meeting.
- Fallback: mute the Mac's microphone (Teams will not show it).

## Stages (each ends with the User trying it)

0. Claude builds a tiny Teams mute test; the User runs it in a meeting.
1. Claude builds the app shell with the mute module.
2. Claude adds Caps Canaveral and Claude Voice.
3. Claude adds My Widgets.
4. Claude adds Rectangle.
5. Claude adds Maccy.
6. Claude adds the BetterTouchTool parts, drawn gestures last.

## Settings

Every ported module reads and writes the standalone app's existing preferences and data in place (not a copy).

## State (2026-12-23)

Built and installed, not yet tried (docs/TRY.md). Pushed: own tools' patches are on their `main`, the forks' on their
`brol` branch. CI tests and builds every push to `main`; a `vX.Y.Z` tag signs, notarizes and publishes a release.
