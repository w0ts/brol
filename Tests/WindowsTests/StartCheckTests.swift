import Testing
@testable import Windows

struct StartCheckTests {
    @Test func standaloneRectangleBlocksTheModule() {
        #expect(StartProblem.current(standaloneRunning: true, trusted: true) == .standaloneRunning)
    }

    @Test func accessibilityIsRequired() {
        #expect(StartProblem.current(standaloneRunning: false, trusted: false) == .noAccessibility)
    }

    @Test func startsWhenAloneAndTrusted() {
        #expect(StartProblem.current(standaloneRunning: false, trusted: true) == nil)
    }
}
