# Rectangle inside Brol (the Windows module)

Rectangle is compiled into Brol from the `Vendor/Rectangle` submodule (w0ts fork of rxhanson/Rectangle, MIT; its
`LICENSE` and copyright notices stay in the submodule). Our patches are on the fork's `brol` branch.

## Layout

| Path | What |
|---|---|
| `Modules/Windows/Core/Rectangle` | symlink to the submodule's sources; with `Core/Embed` it is the `Rectangle` SwiftPM target |
| `Modules/Windows/Core/Embed` | our code that has to be inside Rectangle's module |
| `Modules/Windows/Module` | the `BrolModule` |
| `Modules/Windows/CShim`, `Upstream` | the bridging header's declaration; aliases for two MASShortcut classes |
| `project.yml` | Rectangle's asset catalog, strings and storyboards, copied into Brol.app where its code looks |

## Preferences

Brol reads and writes `com.knollsoft.Rectangle` in place, so standalone Rectangle and Brol share one configuration.
The module refuses to start while standalone Rectangle runs.

- `Embed/RectangleStore.swift` shadows `UserDefaults.standard` inside the module, so upstream's code needs no patch.
- `Embed/RectangleShortcuts.swift` shadows `MASShortcutView` and `MASShortcutBinder`, which would otherwise bind to
  Brol's own domain.
- Brol never writes `lastVersion` or runs upstream's version migrations; standalone Rectangle does that.
- `~/Library/Application Support/Rectangle/RectangleConfig.json` is imported on first start, as upstream does.
- Settings are cached once read. After changing them in standalone Rectangle, restart Brol.

## Not in Brol

Status item, Sparkle updates, "Launch on login", "Hide menu bar icon", the welcome and authorization windows, the
conflicting-apps alert, and the `rectangle://` URL scheme.

## Patches on the `brol` branch

Each is inside `#if RECTANGLE_EMBEDDED` or is a neutral refactor (`removeHooks()` split out of the monitors' `stop()`),
except `customModuleProvider` removed from `LogViewer.storyboard`, so the classes resolve when Brol builds it.

`AppDelegate` (no `@main`, no Sparkle, `startEmbedded` at the end), `EventMonitor` (suspend and resume),
`ApplicationToggle`, `TodoManager`, `StackBadgeManager`, `LayoutHelperManager`, `NewWindowActionManager` (idle while
the module is off), `RectangleStatusItem`, `LaunchOnLogin`, `AppSettingsView`, `Config` (version).

## Taking an upstream update

1. In `Vendor/Rectangle` (add the remote once: `git remote add upstream https://github.com/rxhanson/Rectangle.git`):

       git fetch upstream --tags
       git checkout brol
       git rebase v<new>

2. Set `upstreamVersion` and `upstreamBuild` in `Core/Embed/RectangleHost.swift` (a test compares them).
3. Compare upstream's changes to `applicationDidFinishLaunching` with `startEmbedded`, and look for new event
   monitors, hot keys or timers that bypass `EventMonitor` and `MASShortcutBinder`: `stop()` has to remove them.
4. Check the pinned `MASShortcut` and new packages in `Rectangle.xcodeproj` against `Package.swift`, and new resource
   files against `rectangleResources` there and `project.yml`.
5. `swift test`, `./build.sh`, then try it in the app.
6. Commit the new submodule pointer.

## Settings

Rectangle's four settings view controllers are shown as tabs in Brol's Preferences window
(`RectangleHost.settingsPanes()`), and its menu's "Settings…" item is hidden. On the submodule's `brol` branch the
Shortcuts tab does not resize the window it is in.
