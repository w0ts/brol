import Testing
@testable import MiddleClick

struct PolicyTests {
    @Test func aPhysicalClickDuringTheTouchSuppressesTheMiddleClick() {
        let tap = Tap(duration: 0.2)
        #expect(ClickPolicy.suppresses(tap, buttonHeld: false, secondsSinceClick: 0.1))
        #expect(ClickPolicy.suppresses(tap, buttonHeld: true, secondsSinceClick: 30))
        #expect(!ClickPolicy.suppresses(tap, buttonHeld: false, secondsSinceClick: 3))
    }

    @Test func magicMouseIsNotATrackpad() {
        #expect(TrackpadFilter.isTrackpad(width: 16000, height: 11500))
        #expect(!TrackpadFilter.isTrackpad(width: 5150, height: 9050))
        #expect(TrackpadFilter.isTrackpad(width: 0, height: 0))
    }

    @Test func conflictingSystemGesturesAreNamed() {
        #expect(SystemGestures(threeFingerDrag: false, threeFingerTap: 0).conflicts.isEmpty)
        #expect(SystemGestures(threeFingerDrag: true, threeFingerTap: 0).conflicts.count == 1)
        #expect(SystemGestures(threeFingerDrag: true, threeFingerTap: 2).conflicts.count == 2)
    }
}
