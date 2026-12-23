import CoreGraphics
import Foundation

/// Types a shortcut into the focused app.
enum ShortcutSender {
    private static let arrows: ClosedRange<UInt16> = 123...126

    static func send(_ shortcut: KeyShortcut) {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let down = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: true),
              let up = CGEvent(keyboardEventSource: source, virtualKey: shortcut.keyCode, keyDown: false)
        else {
            NSLog("Brol Gestures: could not create the key events")
            return
        }
        let flags = flags(for: shortcut)
        down.flags = flags
        up.flags = flags
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
    }

    private static func flags(for shortcut: KeyShortcut) -> CGEventFlags {
        let bits: [(KeyModifiers, CGEventFlags)] = [
            (.control, .maskControl), (.option, .maskAlternate), (.shift, .maskShift), (.command, .maskCommand),
            (.function, .maskSecondaryFn),
        ]
        // A real arrow key carries these two; some system shortcuts look for them.
        let arrow: CGEventFlags = arrows.contains(shortcut.keyCode) ? [.maskSecondaryFn, .maskNumericPad] : []
        return bits.filter { shortcut.modifiers.contains($0.0) }.reduce(arrow) { $0.union($1.1) }
    }
}
