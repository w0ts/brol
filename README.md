# Brol

> ## [→ w0ts.github.io/brol](https://w0ts.github.io/brol/)
> **What Brol is, how to install and use it: on the site.**
> This README is for developers.

One macOS menu bar app (Swift, macOS 26) that holds several small tools as modules, off until switched on. MIT.
It is the author's own collection, made after getting tired of having 20 little programs.

## Modules

| Module | What it does | Built from |
|---|---|---|
| Mic Mute | One shortcut for the Mac's microphone, in every call app: tap to mute, hold to talk | Brol |
| Launcher | Type a few letters, open the app | [Caps Canaveral](https://github.com/w0ts/caps-canaveral) |
| Claude Voice | Claude's spoken alerts: mute, volume and voice replies | [Claude Voice](https://github.com/w0ts/claude-code-voice) |
| Widgets | Wind, tides, webcams and Claude usage | [My Widgets](https://github.com/w0ts/MyWidgets) |
| Windows | Move and resize windows with shortcuts and by dragging | [Rectangle](https://github.com/rxhanson/Rectangle) |
| Clipboard | Clipboard history, and a fix for copy and paste with an iPhone when it stops working | [Maccy](https://github.com/p0deje/Maccy) |
| Middle Click | A three-finger trackpad tap sends a middle click | Brol |
| Mouse Gestures | Hold the right button and draw a shape to run a shortcut, a media key or a window action | Brol |
| Logitech | Unifying and Bolt pairing, a wheel that stays in ratchet, battery warnings and keyboard backlight | Brol, partly ported from [OpenLogi](https://github.com/AprilNEA/OpenLogi) |
| Backups | Is everything backed up? An rclone sync, Time Machine and servers over ssh, with a notification when not | Brol |
| Cleanup | What can go when the disk fills up: build folders, caches, merged worktrees, Time Machine's snapshots. You pick | Brol |
| System Monitor | CPU, GPU, memory, disk, network, fans and battery in one panel, with live gauges in the menu bar | Brol, sensors read as in [Stats](https://github.com/exelban/stats) and [macmon](https://github.com/vladkens/macmon) |
| Dark Mode | One shortcut, ⌃⌥⌘T, to go from Light to Dark to Auto | Brol, after [Nightfall](https://github.com/r-thomson/Nightfall) |
| Murmuration Screen Mirroring | This Mac's screen in DJI Goggles 3 that run Murmuration, over USB or Wi-Fi | [Murmuration](https://github.com/w0ts/murmuration) |

Pairing with a Logi Bolt receiver has only been tested against a simulated receiver so far, not on real hardware.

Brol is not affiliated with these projects. Modules built from a standalone app use that app's existing settings.

## Build

Needs macOS 26, Xcode with Swift 6.2 or later, and [XcodeGen](https://github.com/yonaskolb/XcodeGen).

```bash
git clone --recurse-submodules https://github.com/w0ts/brol.git
cd brol
swift test      # logic tests
./build.sh      # build/Build/Products/Release/Brol.app
```

Builds are signed ad hoc by default. To sign with your own identity, set `CODE_SIGN_IDENTITY` and `DEVELOPMENT_TEAM`
in a git-ignored `Local.xcconfig` (see `Signing.xcconfig`).

## Release

Push a tag `vX.Y.Z`. `.github/workflows/release.yml` runs the tests, then builds, signs and notarizes the app and
publishes a disk image for people and a zip for the app's own updater (Apple silicon only). Started by hand, it does
the same but only leaves them as an artifact.

## Layout

| Path | What |
|---|---|
| `App/` | The app target |
| `Sources/BrolKit/` | The shell: menu, Preferences window, module contract (`BrolModule.swift`) |
| `Modules/<Name>/` | One folder per module |
| `Vendor/` | The existing tools, as git submodules; Brol's patches to the forks are on their `brol` branch |
| `Tests/` | Logic tests |
| `mac-app.json` | The disk image and the files of a release, made by [mac-app-kit](https://github.com/w0ts/mac-app-kit) as is the updater |
| `site/` | The user page, laid out from `site.json` and published by `.github/workflows/pages.yml` |
| `docs/` | The plan, first-run notes, and how [Rectangle](docs/rectangle.md) and [Maccy](docs/maccy.md) are built in |

## Licence

Brol's own code is [MIT](LICENSE). Code from other projects keeps its own licence:

- Rectangle, MIT: [Rectangle-LICENSE.txt](Modules/Windows/Rectangle-LICENSE.txt)
- Maccy, MIT: [Maccy-LICENSE.txt](Modules/Clipboard/Maccy-LICENSE.txt)
- OpenLogi, MIT: [Logitech-NOTICE.txt](Modules/Logitech/Logitech-NOTICE.txt)
- Murmuration's screen mirroring, MIT: [LICENSE](Vendor/Murmuration/helpers/source/LICENSE), and the libraries in it, MIT
  and BSD 3-clause: [THIRD-PARTY-NOTICES](Vendor/Murmuration/helpers/source/THIRD-PARTY-NOTICES)
- Tide data (XTide / OpenCPN), **non-commercial use only**, not MIT:
  [TIDE-DATA-NOTICE.txt](https://github.com/w0ts/MyWidgets/blob/main/data/TIDE-DATA-NOTICE.txt)
- MASShortcut (used by Rectangle), BSD 2-clause: `LICENSE` in the `Vendor/MASShortcut` submodule
