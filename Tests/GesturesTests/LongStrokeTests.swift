import Testing
@testable import Gestures

@Suite struct LongStrokeTests {
    @Test func aVeryLongDragStopsGrowing() {
        var machine = RightButtonMachine().down(at: GesturePoint(x: 0, y: 0), native: false).machine
        for step in 1...(RightButtonMachine.longest + 100) {
            machine = machine.drag(to: GesturePoint(x: Double(step) * 20, y: 0)).machine
        }
        guard case .drawing(let points) = machine.phase else {
            Issue.record("expected a drawing")
            return
        }
        #expect(points.count == RightButtonMachine.longest)
    }
}
