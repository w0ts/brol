import Testing
@testable import Gestures

struct RightButtonMachineTests {
    private func point(_ x: Double, _ y: Double = 0) -> GesturePoint { GesturePoint(x: x, y: y) }

    private func pressed() -> RightButtonMachine {
        RightButtonMachine().down(at: point(0), native: false).machine
    }

    @Test func aPlainClickIsHeldBackThenReplayed() {
        let down = RightButtonMachine().down(at: point(0), native: false)
        #expect(down.verdict == .hold)
        let jitter = down.machine.drag(to: point(3, 2))
        #expect(jitter.verdict == .moveOnly)
        #expect(jitter.effect == .none)
        let up = jitter.machine.up(at: point(3, 2))
        #expect(up.verdict == .replayClick)
        #expect(up.machine.phase == .idle)
    }

    @Test func movingPastTheThresholdDrawsAndNeverClicks() {
        let start = pressed().drag(to: point(40))
        #expect(start.effect == .begin([point(0), point(40)]))
        let more = start.machine.drag(to: point(80))
        #expect(more.effect == .extend(point(80)))
        let up = more.machine.up(at: point(120))
        #expect(up.verdict == .swallow)
        #expect(up.effect == .finish([point(0), point(40), point(80), point(120)]))
        #expect(up.machine.phase == .idle)
    }

    @Test func comingBackToTheStartIsStillAGesture() {
        let drawn = pressed().drag(to: point(50)).machine.drag(to: point(0)).machine
        #expect(drawn.up(at: point(0)).verdict == .swallow)
    }

    @Test func aNativePressPassesEverythingThrough() {
        let down = RightButtonMachine().down(at: point(0), native: true)
        #expect(down.verdict == .pass)
        let drag = down.machine.drag(to: point(100))
        #expect(drag.verdict == .pass)
        #expect(drag.machine.up(at: point(100)).verdict == .pass)
    }

    @Test func strayEventsPassThrough() {
        #expect(RightButtonMachine().drag(to: point(9)).verdict == .pass)
        #expect(RightButtonMachine().up(at: point(9)).verdict == .pass)
    }

    @Test func anInterruptionForgetsTheGestureAndErasesTheTrail() {
        let drawing = pressed().drag(to: point(40)).machine
        let reset = drawing.interrupted()
        #expect(reset.effect == .cancel)
        #expect(reset.machine.phase == .idle)
        // The release that follows reaches the app: nothing is invented, nothing stays pressed.
        #expect(reset.machine.up(at: point(40)).verdict == .pass)
        #expect(pressed().interrupted().machine.phase == .idle)
    }

    @Test func aPressAfterALostReleaseStartsAfresh() {
        let drawing = pressed().drag(to: point(40)).machine
        let again = drawing.down(at: point(5), native: false)
        #expect(again.effect == .cancel)
        #expect(again.machine.phase == .pending(point(5)))
    }
}
