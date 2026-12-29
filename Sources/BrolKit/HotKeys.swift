import Carbon.HIToolbox
import Foundation

struct HotKeyError: LocalizedError {
    let spec: HotKeySpec
    let status: OSStatus

    var errorDescription: String? { "cannot register the shortcut \(spec.label) (status \(status))" }
}

/// A Carbon global shortcut, with press and release. Needs no permission.
@MainActor
public final class HotKeys {
    nonisolated private static let signature: OSType = 0x4272_4D63  // "BrMc"
    private static var count: UInt32 = 0

    /// Every handler gets every module's shortcuts: this tells them apart.
    let id: EventHotKeyID

    private var handler: EventHandlerRef?
    private var key: EventHotKeyRef?
    private var action: (@MainActor (_ pressed: Bool, _ time: Double) -> Void)?

    public init() {
        id = EventHotKeyID(signature: Self.signature, id: Self.count)
        Self.count += 1
    }

    /// `action` gets the time of the event itself, in seconds, whenever it is delivered.
    public func register(_ spec: HotKeySpec, action: @escaping @MainActor (_ pressed: Bool, _ time: Double) -> Void) throws {
        unregister()
        do {
            try installHandler(for: spec)
            let status = RegisterEventHotKey(spec.keyCode, spec.modifiers, id, GetApplicationEventTarget(), 0, &key)
            guard status == noErr, key != nil else { throw HotKeyError(spec: spec, status: status) }
            self.action = action
        } catch {
            unregister()
            throw error
        }
    }

    public func unregister() {
        if let key { UnregisterEventHotKey(key) }
        key = nil
        action = nil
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
            let time = GetEventTime(event)
            let address = UInt(bitPattern: context), number = id.id
            return MainActor.assumeIsolated {
                guard let pointer = UnsafeRawPointer(bitPattern: address) else { return OSStatus(eventNotHandledErr) }
                let owner = Unmanaged<HotKeys>.fromOpaque(pointer).takeUnretainedValue()
                guard number == owner.id.id, let action = owner.action else { return OSStatus(eventNotHandledErr) }
                action(pressed, time)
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
