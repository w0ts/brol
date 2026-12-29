# MirrorKit in another app

MirrorKit is a Swift package (tools 6.2, macOS 26, arm64 helpers) without dependencies. The app around it adds a status item or a menu,
"Open at Login" and nothing else.

```swift
let mirror = GogglesMirror(MirrorHost(
    helpers: Bundle.main.bundleURL.appending(path: "Contents/Helpers"),
    logSubsystem: "your.bundle.id",
    predecessor: "io.github.w0ts.goggles-mirror"))
mirror.onChange = { /* icon: MirrorMenu.icon(for: mirror.state), text: mirror.state.text */ }
mirror.start()            // once, after launch or when the user switches it on
menu.items = mirror.items()   // each time the menu opens (menuNeedsUpdate)
mirror.stop()             // before the app ends, also on SIGTERM, or when the user switches it off
```

All of it is on the main actor. Make one `GogglesMirror`, and keep it. `stop()` waits until a running screen mirroring has ended:
a moment, and at most 2 s more when `adb` hangs.
Own menu instead of `items()`: `mirror.engine` (start, stop, choices, state), `mirror.menu?.open(.screen)`, `mirror.menu?.open(.home)`,
`mirror.page.state`; call `mirror.lookAgain()` when it opens. The windows for the code and for "Forget" belong to `mirror.menu`.

## Licence

MirrorKit and both helpers are MIT, Copyright (c) 2026 w0ts: `MirrorKit/LICENSE`, `helpers/source/LICENSE`. An app that carries them
has to show that text and `helpers/source/THIRD-PARTY-NOTICES` (the libraries inside `tg-mirror`: MIT and BSD-3-Clause), for example in
its Resources or its About window.

The program on the goggles is another one, and stays AGPL-3.0-or-later. The helpers only talk to it. For the cable they use the message
numbers of tinkerglass's PC display (`helpers/source/src/wire.rs`), and no code of it.

## The helpers

`tg-mirror` and `tg-mirror-capture`, arm64, in one folder: `tg-mirror` starts the other one from beside itself. MirrorKit gets the folder as
`helpers`. If one is missing, `engine` and `menu` are `nil`, and `items()` is one grey line: "App incomplete. Reinstallation required".
As delivered they have only the ad hoc signature of the linker. Copy them into `Contents/Helpers` and sign both with the app's identity and
the hardened runtime, before the app itself. They need no entitlements. Build: `bash helpers/source/build.sh <folder>`
(Rust and Xcode's `swiftc`).

## adb

- `MirrorHost(adb:)` with a path: that program is taken, without a check.
- Without it: the first of `/opt/homebrew/bin/adb`, `/usr/local/bin/adb`, `~/Library/Android/sdk/platform-tools/adb` that Google has
  signed under the name `adb` (team EQHXZ8M8AV), in all its architectures. The reason: `adb` runs as a child of the app, and so with the app's right to record the screen. Homebrew's
  `android-platform-tools` is Google's own file and passes. MirrorKit checks the file before each start, and macOS the program itself as it starts (launch requirement):
  a file exchanged in between is ended before it runs. `PATH` is not searched.
- `tg-mirror` gets the same one in `TG_MIRROR_ADB`; empty means none. Known gap: it is checked when `tg-mirror` starts, and `tg-mirror` then
  starts it by its path without a check. The same holds for `adb` when it starts its own server. Whoever may write to that folder could
  exchange it.
- It is looked for again for each use, so it may be installed later. If there is none: the two items for the web page are grey, "adb Not
  Installed". Screen mirroring over Wi-Fi still works. With Connection on USB the status line says "adb not installed".
- MirrorKit starts `adb`'s server if none runs, and does not end it.

## The web page over USB, and ports

Goggles on the cable: `adb forward tcp:7333` to the page's socket, for http://goggles.localhost:7333/ and `/screen`. Only this Mac reaches it;
an `adb` that serves the whole network (`-a`) is refused. So is one whose place `lsof` cannot show, such as another user's: "USB Connection
Failed".

`adb` listens at 127.0.0.1 only, and a browser may try `[::1]` first. So MirrorKit listens at `[::1]:7333` while the page is ready or its own
forward exists, and passes everything on to 127.0.0.1:7333: no other program can answer there in place of the goggles. At most 64 connections;
one on which nothing moves for 60 s ends, and all end with `stop()`. Tried with `curl` and `URLSession`, not with Safari, Chrome and Firefox.

- A forward that is there already, from any program, is used and not removed. Only one that MirrorKit made is normally removed by
  `stop()`; it can stay if the app ends in the very moment in which it is made. It goes with the cable.
- `tg-mirror` makes a second forward for screen mirroring over the cable: any free port of this Mac, removed as soon as it is connected.
- Something else on 7333, at 127.0.0.1 or `[::1]`: "Port 7333 Used by Another App". No other port is taken in its place.
- Two apps with this version of MirrorKit: `[::1]:7333` belongs to the first one, and the second one says "Port 7333 Used by Another App".
  When the first one has ended, the second one takes over the next time its menu opens. "Goggles Mirror" as delivered does not take it.
- A device list of `adb` that cannot be read: `adb track-devices` is started again after 10 s.
- Page not reachable (goggles' Wi-Fi or Web page off): a window says what is required.

**Port 80 is off** (`hasShortAddress: false`), and nothing listens there. It must stay `false` until three things in `LocalDoor.swift` are
solved: no idle timeout, no handling of errors of `accept`, and programs that bind the port later with a more exact address. With `true` MirrorKit listens itself for http://goggles.localhost/:

- Without root or a password: macOS gives ports below 1024 to any program that binds all addresses (0.0.0.0 and ::), and to none that asks for
  127.0.0.1. So the socket asks for all, but is bound to the interface `lo0` first (`IP_BOUND_IF`, `IPV6_BOUND_IF`). In addition each
  connection that does not come from and go to a loopback address is closed. See `LocalDoor.swift`.
- If somebody has port 80, the item says "Web Page, Port 7333: Port 80 Used by Another App", and 7333 is used. `tailscale serve --http=80`
  is such a case.
- It is open only while goggles are on the cable.

## What must not run twice

| What | What happens |
|---|---|
| `tg-mirror`, from any app or Terminal | The second one says "Screen mirroring already active" (lock `in-use`, see below) |
| The forward on 7333 | Shared, see above. `[::1]:7333` is not |
| The old app "Goggles Mirror" | `mirror.runningPredecessor` is its `NSRunningApplication` while it runs. MirrorKit does not end it: ask the user, then `terminate()` |

The old app removes the forward when it ends, even when it is used by others. MirrorKit notices the end of `predecessor` and makes its own.
Until then both run without a conflict, but the old app also shows its icon. With "Open at Login" it comes back: the user has to switch that
off in it, or in System Settings.

## What is kept, and where

| What | Where | Comes over from the old app |
|---|---|---|
| Pairings with goggles, secret | `~/Library/Application Support/tinkerglass/mirror/pairings.json`, mode 0600, written and read only by `tg-mirror` | By itself: the same file for every app. MirrorKit never reads it |
| Lock, and the addresses of goggles found before | same folder | |
| Connection, screen, goggles' name | The host's `UserDefaults`: `mirror.connection`, `mirror.screen`, `mirror.goggles` | With `predecessor`: copied once, only those not set yet. No secrets |

Nothing is in the Keychain. The app must not be in the App Sandbox: the helpers would get another home folder, and `adb` could not run.

## Permissions and Info.plist

| What | Needs |
|---|---|
| Screen Recording | No key. macOS asks at the first start of screen mirroring, for the app; the helpers use the app's right. The menu has an item for the setting while it is missing. A new signing identity means a new question |
| Local Network | `NSLocalNetworkUsageDescription`. For screen mirroring over Wi-Fi only. No `NSBonjourServices`: the search is `tg-mirror`'s own |
| Accessibility, microphone, Input Monitoring, USB | Not used |

With the hardened runtime no entitlement is needed.
