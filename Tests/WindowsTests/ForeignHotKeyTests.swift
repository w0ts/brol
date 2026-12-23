import Carbon.HIToolbox
import MASShortcut
import Testing

/// Another module's hot key must pass Rectangle's shortcut monitor and reach its own handler.
@MainActor
struct ForeignHotKeyTests {
    @Test func theShortcutMonitorLeavesForeignHotKeysAlone() throws {
        let received = UnsafeMutablePointer<Int>.allocate(capacity: 1)
        received.initialize(to: 0)
        defer { received.deallocate() }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        var handler: EventHandlerRef?
        let count: EventHandlerUPP = { _, _, context in
            context?.assumingMemoryBound(to: Int.self).pointee += 1
            return noErr
        }
        try #require(InstallEventHandler(GetApplicationEventTarget(), count, 1, &spec, received, &handler) == noErr)
        defer { RemoveEventHandler(handler) }
        _ = MASShortcutMonitor.shared()

        var event: EventRef?
        try #require(CreateEvent(nil, spec.eventClass, spec.eventKind, 0, 0, &event) == noErr)
        defer { ReleaseEvent(event) }
        var id = EventHotKeyID(signature: 0x54455354, id: 1)
        SetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID),
                          MemoryLayout<EventHotKeyID>.size, &id)
        SendEventToEventTarget(event, GetEventDispatcherTarget())

        #expect(received.pointee == 1)
    }
}
