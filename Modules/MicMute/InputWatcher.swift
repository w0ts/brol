import CoreAudio
import Foundation

/// Calls back on the main queue when input devices, the default input, a mute, an input volume or whether a device
/// is recording change.
/// Uses the C listener, as removing a listener block from Swift is not reliable.
@MainActor
final class InputWatcher {
    /// What CoreAudio holds a pointer to, from its own thread.
    private final class Relay: Sendable {
        let changed: @MainActor @Sendable () -> Void

        init(_ changed: @escaping @MainActor @Sendable () -> Void) {
            self.changed = changed
        }
    }

    private static let listener: AudioObjectPropertyListenerProc = { _, _, _, context in
        guard let context else { return noErr }
        let relay = Unmanaged<Relay>.fromOpaque(context).takeUnretainedValue()
        DispatchQueue.main.async { MainActor.assumeIsolated { relay.changed() } }
        return noErr
    }

    private let system: CoreAudioInputSystem
    private let relay: Relay
    private let report: (String) -> Void
    private var watched: [CoreAudioProperty] = []

    init(
        system: CoreAudioInputSystem,
        report: @escaping (String) -> Void,
        changed: @escaping @MainActor @Sendable () -> Void
    ) {
        self.system = system
        self.report = report
        relay = Relay(changed)
    }

    /// Listens to the devices present now; call again after a change to pick up new ones.
    func refresh() {
        stop()
        let global = [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultInputDevice]
            .map { CoreAudioProperty(CoreAudioProperty.system, $0) }
        watched = (global + deviceProperties()).filter { property in
            var address = property.address
            let status = AudioObjectAddPropertyListener(property.object, &address, Self.listener, context)
            if status != noErr { report("cannot watch property \(address.mSelector): status \(status)") }
            return status == noErr
        }
    }

    func stop() {
        for property in watched {
            var address = property.address
            let status = AudioObjectRemovePropertyListener(property.object, &address, Self.listener, context)
            // A removed device takes its listeners with it.
            if status != noErr, status != kAudioHardwareBadObjectError {
                report("cannot stop watching property \(address.mSelector): status \(status)")
            }
        }
        watched = []
    }

    private var context: UnsafeMutableRawPointer {
        Unmanaged.passUnretained(relay).toOpaque()
    }

    private func deviceProperties() -> [CoreAudioProperty] {
        do {
            return try system.inputIDs().flatMap { id in
                let volumes = try system.volumeElements(id).map { system.volumeProperty(id, $0) }
                return ([system.muteProperty(id), system.runningProperty(id)] + volumes).filter(\.exists)
            }
        } catch {
            report("cannot watch the input devices: \(error.localizedDescription)")
            return []
        }
    }
}
