import AppKit

/// Tells when the displays go off and on again: nobody sees the menu bar in between.
@MainActor
final class ScreenSleep {
    private let center: NotificationCenter
    private var observers: [NSObjectProtocol] = []

    init(center: NotificationCenter = NSWorkspace.shared.notificationCenter, onSleep: @escaping @MainActor () -> Void,
         onWake: @escaping @MainActor () -> Void) {
        self.center = center
        observers = [(NSWorkspace.screensDidSleepNotification, onSleep), (NSWorkspace.screensDidWakeNotification, onWake)].map { name, action in
            center.addObserver(forName: name, object: nil, queue: .main) { _ in MainActor.assumeIsolated { action() } }
        }
    }

    func stop() {
        observers.forEach(center.removeObserver)
        observers = []
    }
}
