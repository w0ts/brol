import Testing
@testable import MiddleClick

struct TapRecognizerTests {
    private func fingers(_ count: Int, shiftedBy dx: Double = 0, firstID: Int = 1) -> [Finger] {
        (0..<count).map { Finger(id: firstID + $0, x: 0.3 + 0.1 * Double($0) + dx, y: 0.5) }
    }

    /// Feeds (time, fingers) frames and returns the taps recognised along the way.
    private func taps(_ frames: [(Double, [Finger])], settings: TapSettings = TapSettings()) -> [Tap] {
        var recognizer = TapRecognizer(settings: settings)
        return frames.compactMap { time, touching in
            let step = recognizer.feeding(touching, at: time)
            recognizer = step.recognizer
            return step.tap
        }
    }

    @Test func aShortStillThreeFingerTouchIsATap() {
        let found = taps([(1.00, fingers(3)), (1.05, fingers(3)), (1.10, [])])
        #expect(found.count == 1)
        #expect(abs((found.first?.duration ?? 0) - 0.10) < 0.0001)
    }

    @Test func fingersMayLandAndLiftOneAtATime() {
        let found = taps([(1.00, fingers(1)), (1.02, fingers(2)), (1.04, fingers(3)), (1.10, fingers(2)), (1.12, [])])
        #expect(found.count == 1)
    }

    @Test(arguments: [1, 2, 4, 5]) func anotherFingerCountIsNotATap(count: Int) {
        #expect(taps([(1.0, fingers(count)), (1.1, [])]).isEmpty)
    }

    @Test func aFourthFingerArrivingLateCancels() {
        #expect(taps([(1.00, fingers(3)), (1.05, fingers(4)), (1.08, fingers(3)), (1.10, [])]).isEmpty)
    }

    @Test func aSwipeIsNotATap() {
        let found = taps([(1.00, fingers(3)), (1.05, fingers(3, shiftedBy: 0.2)), (1.10, [])])
        #expect(found.isEmpty)
    }

    @Test func movingOutAndBackIsStillASwipe() {
        let found = taps([(1.0, fingers(3)), (1.05, fingers(3, shiftedBy: 0.2)), (1.08, fingers(3)), (1.1, [])])
        #expect(found.isEmpty)
    }

    @Test func aSmallWobbleIsStillATap() {
        #expect(taps([(1.00, fingers(3)), (1.05, fingers(3, shiftedBy: 0.02)), (1.10, [])]).count == 1)
    }

    @Test func restingFingersAreNotATap() {
        #expect(taps([(1.0, fingers(3)), (1.5, fingers(3)), (2.0, [])]).isEmpty)
    }

    @Test func rollingFourDifferentFingersIsNotATap() {
        let found = taps([(1.00, fingers(3)), (1.05, fingers(3, firstID: 2)), (1.10, [])])
        #expect(found.isEmpty)
    }

    @Test func aRejectedTouchDoesNotSpoilTheNextTap() {
        let found = taps([(1.0, fingers(4)), (1.1, []), (2.0, fingers(3)), (2.1, [])])
        #expect(found.count == 1)
    }

    @Test func twoTapsInARowAreTwoTaps() {
        #expect(taps([(1.0, fingers(3)), (1.1, []), (1.2, fingers(3, firstID: 7)), (1.3, [])]).count == 2)
    }

    @Test func emptyFramesAloneDoNothing() {
        #expect(taps([(1.0, []), (1.1, [])]).isEmpty)
    }
}
