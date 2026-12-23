import CoreGraphics

/// A key of the media row, by the system's own key code (`NX_KEYTYPE_*`).
enum MediaKey: String, Codable, CaseIterable, Sendable {
    case playPause, nextTrack, previousTrack

    var label: String {
        switch self {
        case .playPause: "Play/Pause"
        case .nextTrack: "Next Track"
        case .previousTrack: "Previous Track"
        }
    }

    private var code: Int {
        switch self {
        case .playPause: 16
        case .nextTrack: 17
        case .previousTrack: 18
        }
    }

    /// The `data1` of the system event for a press or a release.
    func eventData(down: Bool) -> Int {
        (code << 16) | ((down ? 0xA : 0xB) << 8)
    }
}

/// Something done to the focused window.
enum WindowAction: String, Codable, CaseIterable, Sendable {
    case maximize

    var label: String { "Maximize Window" }
}

enum GestureAction: Codable, Equatable, Sendable {
    case keys(KeyShortcut)
    case media(MediaKey)
    case window(WindowAction)

    var label: String {
        switch self {
        case .keys(let shortcut): shortcut.label
        case .media(let key): key.label
        case .window(let action): action.label
        }
    }
}

/// One screen, in AppKit's coordinates (y upwards from the bottom of the main screen).
struct ScreenArea: Equatable, Sendable {
    let frame: CGRect
    /// Without the menu bar and the Dock.
    let visible: CGRect

    /// Where a window goes to fill the screen that holds most of it. `window` and the result are as
    /// Accessibility has them: y downwards from the top of the main screen, which is `screens.first`.
    static func maximized(_ window: CGRect, on screens: [ScreenArea]) -> CGRect? {
        guard let top = screens.first?.frame.maxY else { return nil }
        func flipped(_ rect: CGRect) -> CGRect {
            CGRect(x: rect.minX, y: top - rect.maxY, width: rect.width, height: rect.height)
        }
        func overlap(_ screen: ScreenArea) -> CGFloat {
            let shared = flipped(screen.frame).intersection(window)
            return shared.isNull ? 0 : shared.width * shared.height
        }
        return screens.max { overlap($0) < overlap($1) }.map { flipped($0.visible) }
    }
}
