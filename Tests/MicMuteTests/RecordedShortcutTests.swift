import Testing
import BrolKit
@testable import MicMute

struct RecordedShortcutTests {
    private let command: UInt = 1 << 20
    private let option: UInt = 1 << 19
    private let control: UInt = 1 << 18
    private let shift: UInt = 1 << 17
    private let capsLock: UInt = 1 << 16

    @Test func appKitModifiersBecomeCarbonOnes() {
        let spec = HotKeySpec(recordedKeyCode: 46, cocoaModifiers: command | shift | capsLock)

        #expect(spec == HotKeySpec(keyCode: 46, modifiers: HotKeySpec.command | HotKeySpec.shift))
        #expect(HotKeySpec(recordedKeyCode: 50, cocoaModifiers: control | option)
            == HotKeySpec(keyCode: 50, modifiers: HotKeySpec.control | HotKeySpec.option))
    }

    @Test func aPlainOrShiftedKeyIsRefused() {
        #expect(HotKeySpec(recordedKeyCode: 46, cocoaModifiers: 0) == nil)
        #expect(HotKeySpec(recordedKeyCode: 46, cocoaModifiers: shift) == nil)
    }

    @Test func whatIsStoredIsReadBack() {
        let spec = HotKeySpec.standard

        #expect(HotKeySpec(stored: spec.stored) == spec)
    }

    @Test func functionKeysAndDigitsHaveNames() {
        #expect(HotKeySpec(keyCode: 96, modifiers: HotKeySpec.control).label == "⌃F5")
        #expect(HotKeySpec(keyCode: 18, modifiers: HotKeySpec.command).label == "⌘1")
    }
}
