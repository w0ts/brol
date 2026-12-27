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
        ("/Applications/A.app", "A", "/Applications/A.app"),
        ("/Users/me/.local/share/claude/versions/2.1.357", "claude", nil),
        ("/usr/bin/ssh", "ssh", nil),
        ("kernel_task", "macOS", nil),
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
        #expect(ProcessCounters.network(text, time: 1).bytes 
            == [0: .init(up: 5, down: 10), 5705: .init(up: 2, down: 1), 7: .init(up: 4, down: 3)])
    }

    @Test func anAppAndItsHelpersAreOne() {
        let helper = "/Applications/Chrome.app/Contents/Helpers/Helper.app/Contents/MacOS/Helper"
        let top = ProcessList.top([
            .init(id: 9, path: helper, value: 3, rates: .init(up: 1, down: 2)), .init(id: 4, path: "/usr/bin/ssh", value: 5),
            .init(id: 5, path: "/Applications/Chrome.app/Contents/MacOS/Chrome", value: 4, rates: .init(up: 4, down: 0)),
        ])
        #expect(top.map(\.name) == ["Chrome", "ssh"])
        #expect(top.first?.value == 7)
        #expect(top.first?.rates == .init(up: 5, down: 2))
    }

    // MARK: Power

    @Test func thePartsAddUpToTheTotal() throws {
        let look = ["CPU": 8.0, "Graphics": 0.5, "Neural Engine": 0, "Memory": 1.5, "Memory Controller": 2.5,
                    "Display": 12.5, "Total Power": 40, "Power Adapter": 44]
        let list = Power.list([look, look.merging(["Total Power": 44]) { $1 }])
        #expect(list.map(\.0) == ["CPU", "Graphics", "Neural Engine", "Memory", "Display", "Everything Else", "Total Power", "Power Adapter"])
        let values = Dictionary(uniqueKeysWithValues: list)
        #expect(values["Memory"] == 4)
        #expect(values["Total Power"] == 42)
        #expect(values["Everything Else"] == 17)
    }

    /// As on a macOS that moved the counter: no 0 W, and no rest that hides it.
    @Test func aCPUWithoutACounterIsLeftOut() {
        #expect(Power.list([["CPU": 0, "Display": 12, "Total Power": 40]]).map(\.0) == ["Display", "Total Power"])
        #expect(Power.list([]).isEmpty)
    }

    // MARK: USB ports

    @Test func portsShowWhatIsPluggedInAndItsPower() {
        let devices = [USBDevice(port: 1, location: 0x0012_0000, name: "Keyboard"), USBDevice(port: 1, location: 0x0010_0000, name: "Hub"),
                       USBDevice(port: 3, location: 0x0210_0000, name: "FM1")]
        let ports = Details.Port.all(places: [(3, "right"), (1, "left-back"), (2, nil)], devices: devices,
                                     power: [["PortIndex": 3, "Watts": 1_183]])
        #expect(ports == [.init(id: 1, name: "Left Back", device: "Hub", watts: nil), .init(id: 2, name: "Port 2", device: nil, watts: nil),
                          .init(id: 3, name: "Right", device: "FM1", watts: 1.183)])
        #expect(USBDevice.port(ofPath: "IOService:/a@10F/hpm2@C/Port-USB-C@3") == 3)
        #expect(USBDevice.port(ofPath: "") == nil)
    }

    // MARK: Sensors and disks

    @Test func aKindOfSensorHasARange() {
        let cores = Details.Temperature(id: "Cores", celsius: [40, 64, 61])
        #expect(cores.range == 40...64)
        #expect(cores.mean == 55)
        #expect(Details.Temperature(id: "SSD", celsius: [28]).range == nil)
        #expect(Details.Temperature(id: "Asleep", celsius: []).mean == nil)
    }

    /// The placeholder is as high as the list that takes its place.
    @Test func theWholePowerListHasItsNames() {
        let look = Dictionary(uniqueKeysWithValues: (Power.names).map { ($0, 1.0) })
        #expect(Power.list([look]).map(\.0) + [Power.battery] == Power.names)
    }

    @Test func performanceCoresOfAnM4Max() throws {
        let keys = (0..<90).map(String.init)
        let cores = try #require(CoreSensors.byCore(keys, cores: 12))
        #expect(cores.count == 12)
        #expect(cores[0] == ["0", "1", "2", "3", "4", "5"])
        #expect(cores[6].first == "45")
        #expect(cores[11].last == "80")
        #expect(CoreSensors.byCore(keys, cores: 10) == nil)
        #expect(CoreSensors.byCore([], cores: 0) == nil)
    }

    /// Two volumes of one disk, measured beside iStat Menus, which showed 60 and 6 percent.
    @Test(arguments: [(Int64(1_275_695), 60), (196_996, 6)]) func volumesCountTheirOwnData(own: Int64, percent: Int) {
        let used = VolumeUse.used(ownBytes: own, freeBytes: 510_779, availableBytes: 583_520, totalBytes: 1_995_218)
        #expect(Int(used * 100) == percent)
    }

    @Test(arguments: [(-0.45, "-450 mW"), (12.84, "12.8 W"), (0, "0 mW"), (-0.0001, "0 mW")]) func measures(value: Double, text: String) {
        #expect(Wording.measure(.init(id: "", value: value, unit: .watts)) == text)
    }

    @Test(arguments: [(0.0, "–"), (12, "12B"), (424_000, "424K"), (15_500_000, "15.5M"), (240_000_000, "240M"), (1_200_000_000, "1.2G")])
    func shortRates(bytes: Double, text: String) {
        #expect(Wording.short(bytes) == text)
    }

    @Test func processRatesNeedBothLooks() {
        let before = ProcessCounters(bytes: [1: .init(up: 100, down: 0), 2: .init(up: 100, down: 0)], time: 0)
        let after = ProcessCounters(bytes: [1: .init(up: 300, down: 8), 2: .init(up: 50, down: 0), 3: .init(up: 900, down: 0)], time: 2)
        #expect(after.rates(since: before) == [1: .init(up: 100, down: 4)])
        #expect(after.rates(since: after).isEmpty)
    }

    @Test func wattsAreAMeanSinceTheFirstLookThatHasTheProcess() {
        let one = EnergyLooks().adding([1: 0, 2: 5_000_000_000, 3: 0, 4: 0], time: 0)
        #expect(one.watts == nil)
        // 2 is a new process with an old number, 3 idles, 4 is gone, 5 came later.
        let looks = one.adding([1: 9_000_000_000, 2: 0, 3: 0, 4: 0, 5: 0], time: 2).adding([1: 12_000_000_000, 2: 0, 3: 1_000, 5: 1_000_000_000], time: 4)
        #expect(looks.watts == [1: 3, 5: 0.5])
    }

    @Test func wattsForgetWhatIsLongAgo() {
        let looks = EnergyLooks().adding([1: 0], time: 0).adding([1: 100_000_000_000], time: 10).adding([1: 106_000_000_000], time: 16)
        #expect(looks.watts == [1: 1])
        #expect(looks.adding([1: 200_000_000_000], time: 300).watts == nil)
        // Two looks with a closed panel, and what macOS adds to the pause.
        #expect(EnergyLooks().adding([1: 0], time: 0).adding([1: 11_000_000_000], time: 11).watts == [1: 1])
    }

    @Test func ratesOverALongPauseAreNotShownAsCurrent() {
        let before = ProcessCounters(bytes: [1: .init(up: 0, down: 0)], time: 0), bytes = [Int32(1): ProcessCounters.Bytes(up: 400, down: 0)]
        #expect(ProcessCounters(bytes: bytes, time: 4).recentRates(since: before) == [1: .init(up: 100, down: 0)])
        #expect(ProcessCounters(bytes: bytes, time: 300).recentRates(since: before) == nil)
    }

    @Test func countersFromLongAgoGiveNoRate() {
        let before = ByteCount(up: 0, down: 0, time: 0)
        #expect(ByteCount(up: 8, down: 4, time: 4).recentRates(since: before) == .init(up: 2, down: 1))
        #expect(ByteCount(up: 8, down: 4, time: 300).recentRates(since: before) == nil)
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
        let frame = PanelPlace.side(height: 200, width: 300, card: CGRect(x: 608, y: 500, width: 284, height: 100),
                                    panel: CGRect(x: 600, y: 100, width: 300, height: 700), screen: screen)
        #expect(frame == CGRect(x: 294, y: 400, width: 300, height: 200))
    }

    @Test func subPanelGoesRightWithoutRoomAndStaysOnTheScreen() {
        let frame = PanelPlace.side(height: 400, width: 300, card: CGRect(x: 108, y: 20, width: 284, height: 50),
                                    panel: CGRect(x: 100, y: 0, width: 300, height: 800), screen: screen)
        #expect(frame == CGRect(x: 406, y: 0, width: 300, height: 400))
    }

    @Test func mainPanelStaysOnTheScreenUnderTheItem() {
        #expect(PanelPlace.main(height: 500, width: 300, item: CGRect(x: 960, y: 800, width: 40, height: 30), screen: screen)
            == CGRect(x: 700, y: 300, width: 300, height: 500))
        // A menu bar that shows over a full screen window: the item reaches into the screen's area.
        #expect(PanelPlace.main(height: 900, width: 300, item: CGRect(x: 500, y: 770, width: 40, height: 30), screen: screen)
            == CGRect(x: 370, y: 0, width: 300, height: 770))
    }

    // MARK: Clicks outside

    @Test func aClickInTheMenuBarIsLeftToTheBarsFirst() {
        var clicks = OutsideClicks()
        // The end of the click that opened the panel.
        #expect(clicks.answer(isDown: false, isInMenuBar: true) == .stay)
        #expect(clicks.answer(isDown: true, isInMenuBar: true) == .stay)
        #expect(clicks.answer(isDown: false, isInMenuBar: true) == .closeUnlessDone)
        #expect(clicks.answer(isDown: false, isInMenuBar: true) == .stay)
    }

    @Test func aClickInAnotherAppClosesAtOnce() {
        var clicks = OutsideClicks()
        #expect(clicks.answer(isDown: true, isInMenuBar: false) == .close)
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
        // Virtual Macs, as in CI, have no sensors.
        case .gpu, .network, .sensors, .battery: break
        }
    }
}
