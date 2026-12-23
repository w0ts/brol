import AppKit
import IOKit

struct DeviceWatchFailed: LocalizedError {
    var errorDescription: String? { "Cannot watch for trackpads being connected" }
}

/// Reports when the set of trackpads may have changed: one connected or removed, or the Mac woke up.
@MainActor
final class DeviceWatcher {
    private let onChange: () -> Void
    private let onSleep: () -> Void
    private var port: IONotificationPortRef?
    private var iterators: [io_iterator_t] = []
    private var observers: [NSObjectProtocol] = []

    init(onChange: @escaping () -> Void, onSleep: @escaping () -> Void) {
        self.onChange = onChange
        self.onSleep = onSleep
    }

    func start() throws {
        guard let port = IONotificationPortCreate(kIOMainPortDefault) else { throw DeviceWatchFailed() }
        self.port = port
        IONotificationPortSetDispatchQueue(port, .main)
        do {
            try watch(kIOFirstMatchNotification, on: port)
            try watch(kIOTerminatedNotification, on: port)
        } catch {
            stop()
            throw error
        }
        let center = NSWorkspace.shared.notificationCenter
        observers = [
            center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onChange() }
            },
            center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.onSleep() }
            },
        ]
    }

    func stop() {
        observers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        iterators.forEach { IOObjectRelease($0) }
        iterators = []
        if let port { IONotificationPortDestroy(port) }
        port = nil
    }

    /// The watcher must be stopped before it is released: IOKit holds an unretained pointer to it.
    private func watch(_ notification: String, on port: IONotificationPortRef) throws {
        let callback: IOServiceMatchingCallback = { context, iterator in
            DeviceWatcher.drain(iterator)
            guard let context else { return }
            MainActor.assumeIsolated {
                Unmanaged<DeviceWatcher>.fromOpaque(context).takeUnretainedValue().onChange()
            }
        }
        var iterator: io_iterator_t = 0
        let result = IOServiceAddMatchingNotification(
            port, notification, IOServiceMatching("AppleMultitouchDevice"), callback,
            Unmanaged.passUnretained(self).toOpaque(), &iterator
        )
        guard result == KERN_SUCCESS else { throw DeviceWatchFailed() }
        iterators.append(iterator)
        // Draining arms the notification; what is there already is picked up by the first attach.
        Self.drain(iterator)
    }

    private nonisolated static func drain(_ iterator: io_iterator_t) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            IOObjectRelease(service)
        }
    }
}
