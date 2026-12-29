# Goggles Mirror: texts, old and new

2026-12-29. Texts only, no change of behaviour. NAME, REASON and numbers are filled in by the program.

| Place | Old | New |
|---|---|---|
| Menu, status line | Enter Code | Pairing code required |
| Menu, status line | Mirroring: Wi-Fi | Screen mirroring: Wi-Fi |
| Menu, status line | Mirroring: Wi-Fi, 58 fps | Screen mirroring: Wi-Fi, 58 fps |
| Menu, status line | Several goggles found. Choose one | Multiple goggles found. Selection required |
| Menu, status line | Screen mirroring stopped unexpectedly | Screen mirroring interrupted |
| Menu, status line | Screen Recording not allowed | Screen recording permission missing |
| Menu, status line | App incomplete. Reinstall | App incomplete. Reinstallation required |
| Menu | Allow Screen Recording… | Screen Recording Permission… |
| Menu | Forget the Goggles… | Forget Paired Goggles… |
| Menu | View Goggles Screen on This Mac | Goggles Screen on Mac |
| Window "Forget" | Forget the goggles? | Forget paired goggles? |
| Window "Forget" | Next Wi-Fi connection requires a new code. | New pairing code required for Wi-Fi |
| Window for the code | Enter the code shown in the goggles | Pairing code |
| Window for the code | Connecting to “NAME”. No code shown: wrong device, cancel. | Goggles: “NAME”. No code visible: wrong device, cancel |
| Menu, broken app | The app is incomplete. Install it again | App incomplete. Reinstallation required |
| macOS permission "Local Network" | Goggles Mirror finds your goggles on this network and mirrors this Mac's screen to them. | Goggles search and screen mirroring over Wi-Fi |
| Status line and command line | tinkerglass not running on the goggles | Software not running on goggles |
| Status line and command line | (new) | adb not installed |
| Status line and command line | "Screen mirroring from Mac" is off, or goggles in use | "Screen mirroring from Mac" off, or goggles in use |
| Status line and command line | Version mismatch: update app or goggles | Version mismatch. App or goggles update required |
| Status line and command line | Unknown goggles. Nothing sent. After a reset: Forget the Goggles | Unknown goggles. Nothing sent. After a goggles reset: Forget Paired Goggles |
| Status line and command line | Wrong code. Start again for a new code | Wrong code. New code: restart screen mirroring |
| Status line and command line | Too many wrong codes. Try again in 1 minute | Too many wrong codes. Next attempt in 1 minute |
| Status line and command line | All pairings are removed. | All pairings removed |
| Status line and command line | Goggles not found. Same Wi-Fi, "Screen mirroring from Mac" on | Goggles not found. Required: same Wi-Fi, "Screen mirroring from Mac" on |
| Status line and command line | The screen's pictures are broken: REASON | Video stream error: REASON |
| Status line and command line | , from this screen to the panel 80 ms (19 of 20 below 95), decoding 6.0 ms, dropped 3 | , latency 80 ms (95 %: 95 ms), decoding 6.0 ms, dropped frames 3 |
| Status line and command line | No screen image from macOS | No screen capture from macOS |
| Status line and command line | tg-mirror-capture start failed: REASON | tg-mirror-capture not started: REASON |
| Command line | Searching for goggles on Wi-Fi... | Searching over Wi-Fi... |
| Command line | over the cable | USB |
| Command line | over the Wi-Fi | Wi-Fi |
| Command line | Mirroring Wi-Fi. Stop: Ctrl-C, or Back on the goggles | Screen mirroring: Wi-Fi. Stop: Ctrl-C, or Back on the goggles |
| Command line | 60 pictures/s | 60 fps |
| Command line | Several goggles found. Choose one by name: NAMES | Multiple goggles found. Name required: NAMES |
| Command line | Enter the code shown in "NAME". No code shown: wrong device. Stop: Ctrl-C | Pairing code required. Goggles: "NAME". No code visible: wrong device. Stop: Ctrl-C |
| Command line, --help | Mirrors the Mac screen to the goggles. Stop: Ctrl-C, or Back on the goggles.<br>First connection over Wi-Fi: enter the code shown in the goggles. | Screen mirroring from Mac to goggles. Stop: Ctrl-C, or Back on the goggles.<br>First Wi-Fi connection: pairing code from the goggles required. |
| Command line, --help | goggles name, also one that begins with - | goggles name, leading - allowed |
| Command line, --help | print statistics | latency and frame statistics |
| Screen capture, command line | `<pictures a second>` | `<fps>` |
| Screen capture, command line | This Mac's encoder does not start ( | Video encoder not available ( |
| Screen capture, command line | not taken:  | Encoder setting not supported:  |
| Screen capture, command line | The screen is not given any more:  | Screen capture interrupted:  |
| Screen capture, command line | That screen is not there | Selected screen not connected |
| Screen capture, command line | The screen cannot be taken:  | Screen capture failed:  |

## Unchanged

- Status: Off, Starting…, Searching…, Selected screen not connected
- Menu: Start Screen Mirroring, Stop Screen Mirroring, Connection, Automatic, USB, Wi-Fi, Screen, Main Screen, Goggles, Open at Login, Quit Goggles Mirror
- Menu, web page over USB, the same for Goggles Screen on Mac: Web Page; Web Page: adb Not Installed; Web Page: No Goggles on USB; Web Page, Port 7333: Port 80 Used by Another App; Web Page, Port 7333: Port 80 Not Available; Web Page: Port 7333 Used by Another App; Web Page: USB Connection Failed
- Window, page off: Web page not available. Required on goggles: Wi-Fi on, Web page on
- Buttons: Connect, Forget, Cancel. Field: Code
- From `tg-mirror`: Goggles not responding, Goggles not responding. Check Wi-Fi, Not available: drone connected or receiver active, Pairing failed, No network connection, No goggles on USB, Screen mirroring already active, Display error on the goggles (code 1), PC display not responding, Stopped

The texts from `tg-mirror` are in `os/mirror` (patch `forks/worktrees/idle-load/patches/2-mirror-words.patch`, against `load-nine`). Texts after a colon (REASON) come from macOS.
