import CoreGraphics
import Foundation
import IOKit.ps
@testable import Monitor
import Testing

struct DetailsTests {
    // MARK: Processes

    @Test func psLinesKeepSpacesInThePath() {
        let text = "  610  33.1 553296 /System/WindowServer\n 1631   2.0   1024 /Applications/IntelliJ IDEA.app/Contents/MacOS/idea\nnot a line\n"
        #expect(ProcessList.parse(text) == [
            .init(pid: 610, cpu: 33.1, residentBytes: 553_296 * 1024, path: "/System/WindowServer"),
            .init(pid: 1631, cpu: 2, residentBytes: 1_048_576, path: "/Applications/IntelliJ IDEA.app/Contents/MacOS/idea"),
        ])
    }

    @Test(arguments: [
        ("/Applications/IntelliJ IDEA.app/Contents/MacOS/idea", "IntelliJ IDEA", "/Applications/IntelliJ IDEA.app"),
        ("/Applications/A.app/Contents/Helpers/B.app/Contents/MacOS/b", "b", "/Applications/A.app"),
        ("/usr/bin/ssh", "ssh", nil),
        ("kernel_task", "kernel_task", nil),
    ]) func processNames(path: String, name: String, app: String?) {
        let process = ProcessUse(id: 1, path: path, value: 1)
        #expect(process.name == name)
        #expect(process.appPath == app)
    }

    @Test func topIsTheLargestWithoutIdleOnes() {
        let uses = (0..<20).map { ProcessUse(id: $0, path: "p", value: Double($0)) }
        #expect(ProcessList.top(uses).map(\.id) == [19, 18, 17, 16, 15, 14, 13, 12])
        #expect(ProcessList.top([.init(id: 1, path: "p", value: 0)]).isEmpty)
    }

    @Test func nettopLinesWithDotsAndCommasInTheName() {
        let text = ",bytes_in,bytes_out,\nkernel_task.0,10,5,\nio.tailscale.ip.5705,1,2,\nodd, name.7,3,4,\n"
        #expect(ProcessCounters.network(text, time: 1).bytes == [0: 15, 5705: 3, 7: 7])
    }

    @Test func processRatesNeedBothLooks() {
        let before = ProcessCounters(bytes: [1: 100, 2: 100], time: 0)
        let after = ProcessCounters(bytes: [1: 300, 2: 50, 3: 900], time: 2)
        #expect(after.rates(since: before) == [1: 100])
        #expect(after.rates(since: after).isEmpty)
    }

    @Test func ratesOverALongPauseAreNotShownAsCurrent() {
        let before = ProcessCounters(bytes: [1: 0], time: 0)
        #expect(ProcessCounters(bytes: [1: 400], time: 4).recentRates(since: before) == [1: 100])
        #expect(ProcessCounters(bytes: [1: 400], time: 300).recentRates(since: before) == nil)
    }

    @Test func oneAddressOfEachKindPerInterface() {
        let all = [("en1", "10.0.0.2"), ("en0", "2a01::1"), ("en0", "2a01::2"), ("en0", "192.168.1.5")]
            .map { Details.Address(interface: $0, text: $1) }
        #expect(Details.Address.main(of: all).map(\.text) == ["192.168.1.5", "2a01::1", "10.0.0.2"])
    }

    // MARK: Wording

    @Test(arguments: [(30.0, "Less than a minute"), (3_600, "1 hour"), (218_000, "2 days, 12 hours"), (3_720, "1 hour, 2 minutes")])
    func uptime(seconds: Double, text: String) {
        #expect(Wording.uptime(seconds) == text)
    }

    // MARK: Battery

    private static func source(_ state: String, charging: Bool, full: Int = -1, empty: Int = -1) -> [String: Any] {
        [kIOPSCurrentCapacityKey: 40, kIOPSMaxCapacityKey: 80, kIOPSPowerSourceStateKey: state,
         kIOPSIsChargingKey: charging, kIOPSTimeToFullChargeKey: full, kIOPSTimeToEmptyKey: empty]
    }

    @Test func batteryStates() {
        #expect(Reading.Battery(description: Self.source(kIOPSACPowerValue, charging: true, full: 72))
            == .init(level: 0.5, state: .charging, minutes: 72))
        #expect(Reading.Battery(description: Self.source(kIOPSBatteryPowerValue, charging: false, empty: 161))
            == .init(level: 0.5, state: .onBattery, minutes: 161))
        #expect(Reading.Battery(description: Self.source(kIOPSBatteryPowerValue, charging: false))
            == .init(level: 0.5, state: .onBattery))
        #expect(Reading.Battery(description: Self.source(kIOPSACPowerValue, charging: false, empty: 10))
            == .init(level: 0.5, state: .notCharging))
        #expect(Reading.Battery(description: [:]) == nil)
    }

    // MARK: Place of the sub panel

    private let screen = CGRect(x: 0, y: 0, width: 1000, height: 800)

    @Test func subPanelGoesLeftLevelWithItsCard() {
        let frame = SidePlace.frame(size: CGSize(width: 300, height: 200), card: CGRect(x: 608, y: 500, width: 284, height: 100),
                                    panel: CGRect(x: 600, y: 100, width: 300, height: 700), screen: screen)
        #expect(frame == CGRect(x: 294, y: 400, width: 300, height: 200))
    }

    @Test func subPanelGoesRightWithoutRoomAndStaysOnTheScreen() {
        let frame = SidePlace.frame(size: CGSize(width: 300, height: 400), card: CGRect(x: 108, y: 20, width: 284, height: 50),
                                    panel: CGRect(x: 100, y: 0, width: 300, height: 800), screen: screen)
        #expect(frame == CGRect(x: 406, y: 0, width: 300, height: 400))
    }

    // MARK: On this Mac

    @Test(.timeLimit(.minutes(1)), arguments: Section.allCases) func everySectionReads(section: Section) async throws {
        let reader = DetailReader()
        let details = await reader.read(section)
        #expect(details.section == section)
        switch section {
        case .cpu:
            #expect(details.load.count == 3)
            #expect((details.uptime ?? 0) > 0)
            #expect(details.processes?.isEmpty == false)
        case .memory: #expect(details.processes?.count == ProcessList.length)
        case .disk: #expect(!details.volumes.isEmpty)
        case .gpu, .network, .sensors, .battery: break
        }
    }
}
