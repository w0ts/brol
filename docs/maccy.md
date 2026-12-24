# Clipboard module (Maccy)

[Maccy](https://github.com/p0deje/Maccy) (MIT, Alex Rodionov) compiled into Brol from the `Vendor/Maccy`
submodule. `Modules/Clipboard/Upstream` is a link to `Vendor/Maccy/Maccy`.

## The user's data is used in place

With an installed Maccy, Brol reads and writes Maccy's own files; nothing is copied:

| What | File, under `~/Library/Containers/org.p0deje.Maccy/Data/Library/` |
|---|---|
| Settings, ignore rules, shortcuts | `Preferences/org.p0deje.Maccy.plist` |
| History | `Application Support/Maccy/Storage.sqlite` |

Without Maccy's container, Brol uses `~/Library/Application Support/Brol/Clipboard/`. Uninstalling Maccy with a
tool that also removes its container removes the history.

- macOS protects another app's container and may ask to allow it (Full Disk Access also works). Until it is
  allowed, the module stays off.
- The module stays off, with the reason in the Modules menu, if the settings cannot be read, or if the store's
  schema is not the one Brol was built with. Brol never converts the store.
- While Maccy is running the module is paused: quit Maccy and turn off its "Launch at login".
- KeyboardShortcuts only uses the app's own defaults, so the four `KeyboardShortcuts_*` values are copied from
  Maccy's settings when the module starts, and written back when changed in Brol.

## What differs from Maccy

Not compiled: `MaccyApp.swift`, `AppDelegate.swift` (replaced by `Shim/AppDelegate.swift`, so no status item and
no data migrations), `SoftwareUpdater.swift`, `AppStoreReview.swift`, `GlobalHotKey.swift` (unused upstream too),
`Notifier.swift` (replaced by `Shim/Notifier.swift`: no banner with the text just picked)
and `Intents/` (no Shortcuts app actions). Settings about Maccy's menu bar icon have no effect, and the "menu bar
icon" popup position opens at the pointer.

Patches, on the `brol` branch of the submodule:

| File | Patch |
|---|---|
| `Extensions/Defaults.Keys+Names.swift` | settings come from `MaccyData.preferences` |
| `Storage.swift` | store path is `MaccyData.storeURL` |
| `Clipboard.swift` | `stop()` |
| `Observables/Popup.swift` | the key monitor can be installed again after removal |
| `Observables/Footer.swift` | no "Quit" item (it would quit Brol) |
| `Settings/GeneralSettingsPane.swift` | no login item or update settings |

## Taking an upstream update

1. In `Vendor/Maccy` (remote `upstream` = `https://github.com/p0deje/Maccy.git`):
   `git fetch upstream --tags`, then `git rebase <new tag> brol`.
2. Check what changed: `git diff <old tag> <new tag> -- Maccy.xcodeproj Maccy`.
   - `Models/`: **a schema change makes Brol refuse the current store** until the same Maccy version, run once on
     its own, has converted it. Do not take such an update before that release is installed.
   - Package versions (`Package.resolved` upstream): copy them into `maccyPackages` in `Package.swift`.
   - New files outside the Xcode target, new resources: `maccyExcluded` in `Package.swift`, `project.yml`.
   - New `UserDefaults.standard` or `URL.applicationSupportDirectory` uses: they would point at Brol's own data.
   - New members used on `AppDelegate`: add them to the shim. New migrations in `AppDelegate.swift` run only in
     the standalone app.
3. Copy the new `LICENSE` to `Modules/Clipboard/Maccy-LICENSE.txt`.
4. `swift test && ./build.sh`, then commit the new submodule revision.

Tests never read the real files: `MaccyData` has no default location, and they configure a temporary one.

## Settings

Maccy's five settings panes are shown as tabs in Brol's Preferences window (`MaccySettingsPanes.swift`); on the
submodule's `brol` branch, `AppState.openPreferences` hands over to the host instead of opening Maccy's own window.
