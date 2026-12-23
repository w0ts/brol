import Testing
@testable import BrolKit

@MainActor
private final class FakeProcesses: AppProcesses {
    var running: Set<String>
    var stubborn: Set<String> = []
    var asked: [String] = []

    init(running: Set<String>) { self.running = running }

    func isRunning(_ bundleID: String) -> Bool { running.contains(bundleID) }

    func requestQuit(_ bundleID: String) {
        asked.append(bundleID)
        if !stubborn.contains(bundleID) { running.remove(bundleID) }
    }
}

@MainActor
struct StandaloneQuitterTests {
    private let one = StandaloneApp(bundleID: "one", name: "One")
    private let two = StandaloneApp(bundleID: "two", name: "Two")

    @Test func onlyRunningAppsAreListed() {
        let quitter = StandaloneQuitter(processes: FakeProcesses(running: ["two"]))
        #expect(quitter.running(among: [one, two]) == [two])
    }

    @Test func anAppThatQuitsLeavesNothingBehind() async {
        let processes = FakeProcesses(running: ["one"])
        let left = await StandaloneQuitter(processes: processes).quit([one])
        #expect(left.isEmpty)
        #expect(processes.asked == ["one"])
    }

    @Test func anAppThatStaysIsReported() async {
        let processes = FakeProcesses(running: ["one", "two"])
        processes.stubborn = ["two"]
        let quitter = StandaloneQuitter(processes: processes, attempts: 2, pause: .milliseconds(1))
        #expect(await quitter.quit([one, two]) == [two])
    }
}
