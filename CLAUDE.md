# Brol

One macOS menu bar app (macOS 26) holding several tools as modules. Plan: `docs/PLAN.md`.

## Module contract

- A module lives in `Modules/<Name>/` and implements `BrolModule` (`Sources/BrolKit/BrolModule.swift`).
- The shell owns the only menu bar icon and "Open at Login". A module never adds its own.
  Exception: Monitor has two items of its own, its live bars and the battery (the User, 2026-12-26).
- Settings live in the one Preferences window (`Sources/BrolKit/Preferences/`). A module supplies its pane with
  `makeSettingsViewController()`; the menu keeps quick actions only. `SettingsControllers` has the building blocks,
  including a button for a tool with a window of its own.
- `stop()` undoes everything `start()` did (hot keys, event taps, remaps). Modules are off by default.
- Existing tools are git submodules in `Vendor/`. Patches to them go on a `brol` branch of the submodule.
- Pure logic goes in files without AppKit, with tests in `Tests/`.

## Build

    swift test          # logic tests
    ./build.sh          # Brol.app under build/
    scripts/install.sh  # puts it in /Applications and keeps the placed widgets; never copy it there by hand

Signing: copy an identity into the git-ignored `Local.xcconfig` (see `Signing.xcconfig`).
