import AppKit
import Observation

/// Waits for the next key press inside Brol's own window. A click cancels, and so does Escape.
@MainActor
@Observable
final class KeyRecorder {
    private static let escapeKey: UInt16 = 53

    /// Which button is waiting.
    private(set) var recording: UUID?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var finished: (KeyShortcut) -> Void = { _ in }

    func start(_ id: UUID, finished: @escaping (KeyShortcut) -> Void) {
        cancel()
        recording = id
        self.finished = finished
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .leftMouseDown]) { [weak self] event in
            let isKey = event.type == .keyDown
            let keyCode = event.keyCode
            let modifiers = event.modifierFlags.rawValue
            let swallow = MainActor.assumeIsolated {
                self?.handle(isKey: isKey, keyCode: keyCode, modifiers: modifiers) ?? false
            }
            return swallow ? nil : event
        }
    }

    func cancel() {
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
    }

    /// True when the event was the recorder's: it must not reach the window or a menu.
    private func handle(isKey: Bool, keyCode: UInt16, modifiers: UInt) -> Bool {
        guard isKey else {
            cancel()
            return false
        }
        let done = finished
        cancel()
        let shortcut = KeyShortcut(keyCode: keyCode, cocoaModifiers: modifiers)
        if keyCode != Self.escapeKey || !shortcut.modifiers.isEmpty { done(shortcut) }
        return true
    }
}
