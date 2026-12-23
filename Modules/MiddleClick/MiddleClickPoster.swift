import CoreGraphics

/// Sends the middle click where the pointer is.
enum MiddleClickPoster {
    static func secondsSinceClick() -> Double {
        [CGEventType.leftMouseDown, .rightMouseDown]
            .map { CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: $0) }
            .min() ?? .infinity
    }

    static func buttonHeld() -> Bool {
        [CGMouseButton.left, .right, .center]
            .contains { CGEventSource.buttonState(.combinedSessionState, button: $0) }
    }

    /// Returns false if the events could not be made.
    static func click() -> Bool {
        let source = CGEventSource(stateID: .hidSystemState)
        guard let position = CGEvent(source: nil)?.location else { return false }
        let events = [CGEventType.otherMouseDown, .otherMouseUp].compactMap {
            CGEvent(mouseEventSource: source, mouseType: $0, mouseCursorPosition: position, mouseButton: .center)
        }
        guard events.count == 2 else { return false }
        for event in events {
            event.setIntegerValueField(.mouseEventClickState, value: 1)
            event.post(tap: .cghidEventTap)
        }
        return true
    }
}
