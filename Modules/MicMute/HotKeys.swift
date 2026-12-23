import Carbon.HIToolbox
import Foundation

struct HotKeyError: LocalizedError {
    let spec: HotKeySpec
    let status: OSStatus

    var errorDescription: String? { "cannot register the shortcut \(spec.label) (status \(status))" }
}

/// Carbon global shortcuts, with press and release. Needs no permission.
@MainActor
final class HotKeys {
    nonisolated private static let signature: OSType = 0x4272_4D63  // "BrMc"

    private var handler: EventHandlerRef?
    private var keys: [EventHotKeyRef] = []
    private var actions: [UInt32: @MainActor (_ pressed: Bool) -> Void] = [:]

    /// Registers every shortcut or none.
    func register(_ shortcuts: [(HotKeySpec, @MainActor (Bool) -> Void)]) throws {
        unregister()
        do {
            try installHandler(for: shortcuts[0].0)
            for (index, (spec, action)) in shortcuts.enumerated() {
                let id = EventHotKeyID(signature: Self.signature, id: UInt32(index))
                var key: EventHotKeyRef?
                let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, id, GetApplicationEventTarget(), 0, &key)
                guard status == noErr, let key else { throw HotKeyError(spec: spec, status: status) }
                keys.append(key)
                actions[id.id] = action
            }
        } catch {
            unregister()
            throw error
        }
    }

    func unregister() {
        keys.forEach { UnregisterEventHotKey($0) }
        keys = []
        actions = [:]
        if let handler { RemoveEventHandler(handler) }
        handler = nil
    }

    private func installHandler(for spec: HotKeySpec) throws {
        let kinds = [kEventHotKeyPressed, kEventHotKeyReleased].map {
            EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32($0))
        }
        // Carbon delivers hot key events on the main thread.
        let callback: EventHandlerUPP = { _, event, context in
            var id = EventHotKeyID()
            let status = GetEventParameter(
                event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                nil, MemoryLayout<EventHotKeyID>.size, nil, &id
            )
            guard status == noErr, let context, id.signature == HotKeys.signature else {
                return OSStatus(eventNotHandledErr)
            }
            let pressed = GetEventKind(event) == UInt32(kEventHotKeyPressed)
            let index = id.id
            let address = UInt(bitPattern: context)
            return MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<HotKeys>.fromOpaque(pointer).takeUnretainedValue()
                guard let action = owner.actions[index] else { return OSStatus(eventNotHandledErr) }
                action(pressed)
                return noErr
            }
        }
        let status = InstallEventHandler(
            GetApplicationEventTarget(), callback, kinds.count, kinds,
            Unmanaged.passUnretained(self).toOpaque(), &handler
        )
        guard status == noErr else { throw HotKeyError(spec: spec, status: status) }
    }
}
