import AppKit
import ApplicationServices

/// Carries out a gesture's action.
@MainActor
enum ActionRunner {
    static func run(_ action: GestureAction) {
        switch action {
        case .keys(let shortcut): ShortcutSender.send(shortcut)
        case .media(let key): press(key)
        case .window(.maximize): WindowMaximizer.maximizeFocusedWindow()
        }
    }

    private static func press(_ key: MediaKey) {
        for down in [true, false] {
            let event = NSEvent.otherEvent(
                with: .systemDefined, location: .zero,
                modifierFlags: NSEvent.ModifierFlags(rawValue: down ? 0xA00 : 0xB00), timestamp: 0,
                windowNumber: 0, context: nil, subtype: 8, data1: key.eventData(down: down), data2: -1
            )
            guard let event = event?.cgEvent else {
                NSLog("Brol Gestures: could not create the media key event")
                return
            }
            event.post(tap: .cghidEventTap)
        }
    }
}

/// Fills the screen with the focused window of the front app, through Accessibility.
@MainActor
enum WindowMaximizer {
    private static let timeout: Float = 0.25

    static func maximizeFocusedWindow() {
        guard let front = NSWorkspace.shared.frontmostApplication else { return }
        let screens = NSScreen.screens.map { ScreenArea(frame: $0.frame, visible: $0.visibleFrame) }
        // Accessibility cannot be asked about Brol's own window from Brol's main thread.
        if front.processIdentifier == getpid() {
            if let window = NSApp.keyWindow, let screen = window.screen {
                window.setFrame(screen.visibleFrame, display: true, animate: true)
            }
            return
        }
        let app = AXUIElementCreateApplication(front.processIdentifier)
        AXUIElementSetMessagingTimeout(app, timeout)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            NSLog("Brol Gestures: no focused window to maximize")
            return
        }
        let window = unsafeDowncast(value, to: AXUIElement.self)
        AXUIElementSetMessagingTimeout(window, timeout)
        guard let current = frame(of: window), let target = ScreenArea.maximized(current, on: screens) else { return }
        // Twice the position: a window that could not grow where it was may have been pushed aside.
        move(window, to: target.origin)
        resize(window, to: target.size)
        move(window, to: target.origin)
    }

    private static func frame(of window: AXUIElement) -> CGRect? {
        var origin = CGPoint.zero
        var size = CGSize.zero
        guard read(window, kAXPositionAttribute, .cgPoint, into: &origin),
              read(window, kAXSizeAttribute, .cgSize, into: &size)
        else { return nil }
        return CGRect(origin: origin, size: size)
    }

    private static func read<T>(_ window: AXUIElement, _ name: String, _ type: AXValueType, into result: inout T) -> Bool {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, name as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID()
        else { return false }
        return withUnsafeMutablePointer(to: &result) {
            AXValueGetValue(unsafeDowncast(value, to: AXValue.self), type, $0)
        }
    }

    private static func move(_ window: AXUIElement, to origin: CGPoint) {
        var origin = origin
        write(window, kAXPositionAttribute, AXValueCreate(.cgPoint, &origin))
    }

    private static func resize(_ window: AXUIElement, to size: CGSize) {
        var size = size
        write(window, kAXSizeAttribute, AXValueCreate(.cgSize, &size))
    }

    private static func write(_ window: AXUIElement, _ name: String, _ value: AXValue?) {
        guard let value else { return }
        let result = AXUIElementSetAttributeValue(window, name as CFString, value)
        if result != .success { NSLog("Brol Gestures: the window refused %@ (%d)", name, result.rawValue) }
    }
}
