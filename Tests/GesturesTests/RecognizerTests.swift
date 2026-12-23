import Testing
@testable import Gestures

struct RecognizerTests {
    private static let shapes: [String: [GesturePoint]] = [
        "left": stroke([(400, 0), (0, 0)]),
        "right": stroke([(0, 0), (400, 0)]),
        "up": stroke([(0, 400), (0, 0)]),
        "down left": stroke([(300, 0), (0, 300)]),
        "down then left": stroke([(300, 0), (300, 300), (0, 300)]),
        "down then right": stroke([(0, 0), (0, 300), (300, 300)]),
        "C": arc(from: -45, to: -315),
        "inverted C": arc(from: -135, to: 135),
    ]

    private let recognizer = Recognizer(
        gestures: shapes.sorted { $0.key < $1.key }.map { Gesture(name: $0.key, templates: [$0.value]) }
    )

    private func name(_ points: [GesturePoint]) -> String? {
        recognizer.match(points)?.gesture.name
    }

    @Test func everyShapeIsRecognisedAsItself() {
        for (expected, points) in Self.shapes {
            #expect(name(points) == expected)
        }
    }

    @Test func sizePositionAndSpeedDoNotMatter() {
        #expect(name(stroke([(900, 50), (840, 50)], steps: 3)) == "left")
        #expect(name(stroke([(10, 10), (10, 90), (90, 90)], steps: 90)) == "down then right")
    }

    @Test func aWobblySlightlyTiltedStrokeStillMatches() {
        #expect(name(stroke([(0, 0), (400, 45)], wobble: 4)) == "right")
        #expect(name(stroke([(310, 0), (290, 290), (0, 305)], wobble: 3)) == "down then left")
    }

    @Test func directionMatters() {
        #expect(name(stroke([(0, 0), (400, 0)])) == "right")
        // Up is known, down is not.
        #expect(name(stroke([(0, 0), (0, 400)])) == nil)
        // The "down then left" shape drawn backwards is a different gesture.
        #expect(name(stroke([(0, 300), (300, 300), (300, 0)])) == nil)
    }

    @Test func unknownShapesAndScribblesAreRejected() {
        #expect(name(stroke([(0, 0), (300, 300), (0, 300), (300, 0)])) == nil)
        #expect(name(arc(from: 0, to: 720)) == nil)
    }

    @Test func tooShortOrEmptyStrokesAreRejected() {
        #expect(name([]) == nil)
        #expect(name(stroke([(0, 0), (12, 0)])) == nil)
    }

    @Test func disabledGesturesDoNotMatch() {
        let off = Gesture(name: "left", templates: [stroke([(400, 0), (0, 0)])], isEnabled: false)
        #expect(Recognizer(gestures: [off]).match(stroke([(400, 0), (0, 0)])) == nil)
    }

    @Test func anyOfAGesturesSamplesMatches() {
        let gesture = Gesture(name: "either", templates: [stroke([(0, 0), (400, 0)]), stroke([(0, 400), (0, 0)])])
        #expect(Recognizer(gestures: [gesture]).match(stroke([(0, 90), (0, 0)]))?.gesture.name == "either")
    }
}
