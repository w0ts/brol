import AppKit
import Observation

/// Waits for the next key press with a modifier, inside Brol's own window. Escape or a click cancels.
@MainActor
@Observable
final class ShortcutRecorder {
    private static let escapeKey: UInt16 = 53

    private(set) var recording: MicShortcut?
    @ObservationIgnored private var monitor: Any?
    @ObservationIgnored private var resignObserver: (any NSObjectProtocol)?
    @ObservationIgnored private var finished: (HotKeySpec?) -> Void = { _ in }

    /// `finished` gets nil when cancelled.
    func start(_ action: MicShortcut, finished: @escaping (HotKeySpec?) -> Void) {
        cancel()
        recording = action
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
        resignObserver = NotificationCenter.default.addObserver(
            forName: NSWindow.didResignKeyNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.cancel() }
        }
    }

    func cancel() {
        finish(nil)
    }

    /// True when the event was the recorder's: it must not reach the window or a menu.
    private func handle(isKey: Bool, keyCode: UInt16, modifiers: UInt) -> Bool {
        guard isKey else {
            cancel()
            return false
        }
        if keyCode == Self.escapeKey {
            cancel()
        } else if let spec = HotKeySpec(recordedKeyCode: UInt32(keyCode), cocoaModifiers: modifiers) {
            finish(spec)
        } else {
            NSSound.beep()
        }
        return true
    }

    private func finish(_ spec: HotKeySpec?) {
        guard recording != nil else { return }
        recording = nil
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if let resignObserver { NotificationCenter.default.removeObserver(resignObserver) }
        resignObserver = nil
        finished(spec)
    }
}
