import Testing
@testable import Clipboard

struct HandoffRestartTests {
    @Test func killsTheThreeServicesInOneCall() throws {
        var calls: [(String, [String])] = []

        try HandoffRestart.run { path, arguments in calls.append((path, arguments)) }

        #expect(calls.count == 1)
        #expect(calls.first?.0 == "/usr/bin/killall")
        #expect(calls.first?.1 == ["useractivityd", "sharingd", "pboard"])
    }

    @Test func passesALaunchFailureOn() {
        struct LaunchFailure: Error {}

        #expect(throws: LaunchFailure.self) {
            try HandoffRestart.run { _, _ in throw LaunchFailure() }
        }
    }
}
