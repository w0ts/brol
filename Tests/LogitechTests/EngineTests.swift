import Foundation
import Testing
@testable import Logitech

struct PolicyTests {
    private func reading(_ percent: Int?, charging: Bool = false) -> BatteryReading {
        BatteryReading(percent: percent, charging: charging)
    }

    @Test func oneWarningPerDischarge() {
        var policy = LowBatteryPolicy()
        var warnings = 0
        for value in [reading(30), reading(20), reading(15), reading(22), reading(18), reading(nil)] {
            let step = policy.observing("mouse", value, threshold: 20)
            policy = step.next
            if step.warn { warnings += 1 }
        }
        #expect(warnings == 1)
        let charged = policy.observing("mouse", reading(18, charging: true), threshold: 20)
        #expect(!charged.warn)
        #expect(charged.next.observing("mouse", reading(18), threshold: 20).warn)
    }

    @Test func settingsStartWithRatchetOnAndAreClamped() throws {
        let defaults = try testDefaults()
        #expect(LogitechSettings.load(from: defaults) == LogitechSettings(keepRatchet: true, lowBatteryPercent: 20))
        LogitechSettings(keepRatchet: false, lowBatteryPercent: 90).save(to: defaults)
        #expect(LogitechSettings.load(from: defaults) == LogitechSettings(keepRatchet: false, lowBatteryPercent: 50))
    }
}

func testDefaults() throws -> UserDefaults {
    let name = "brol.logitech.tests.\(UUID().uuidString)"
    let defaults = try #require(UserDefaults(suiteName: name))
    defaults.removePersistentDomain(forName: name)
    return defaults
}

@MainActor
struct EngineTests {
    private let ratchet = long([2, 0x0d, 0x1d, 2, 0xff, 0])
    private let factory = long([2, 0x0d, 0x1d, 2, 10, 0])

    private func engine(_ fake: FakeReceiver) async throws -> LogitechEngine {
        let engine = LogitechEngine(defaults: try testDefaults(), settleDelay: .milliseconds(1))
        engine.attach(id: "usb", productID: 0xc52b, link: fake.link)
        await engine.settle()
        return engine
    }

    @Test func attachingListsDevicesAndSetsRatchet() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        #expect(engine.devices.map(\.name) == ["MX Keys", "MX Master 3"])
        #expect(engine.devices.map(\.batteryText) == ["100 %", "100 %"])
        #expect(engine.devices.last?.wheel == .alwaysRatchet)
        #expect(engine.devices.first?.backlight?.isOn == true)
        #expect(fake.writes == [ratchet])
    }

    @Test func wirelessNotificationsAreTurnedOnAndGivenBack() async throws {
        let fake = FakeReceiver(devices: [:])
        fake.flags = [0, 0, 0]
        let engine = try await engine(fake)
        #expect(fake.flags == [0, 1, 0])
        engine.stop()
        #expect(fake.flags == [0, 0, 0])
    }

    @Test func aReconnectingMouseGetsRatchetAgain() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        fake.devices[2]?.wheel = [2, 10, 10]
        fake.link.receive(short(2, 0x41, 0x04, 0x02))
        await engine.settle()
        #expect(fake.writes == [ratchet, ratchet])
    }

    @Test func theWheelIsGivenBackWhenTheToggleOrTheModuleGoesOff() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        engine.update(LogitechSettings(keepRatchet: false, lowBatteryPercent: 20))
        await engine.settle()
        #expect(fake.writes == [ratchet, factory])
        engine.update(LogitechSettings(keepRatchet: true, lowBatteryPercent: 20))
        await engine.settle()
        engine.stop()
        #expect(fake.writes == [ratchet, factory, ratchet, factory])
        #expect(engine.devices.isEmpty)
    }

    @Test func aStopWhileTheRatchetWriteIsUnansweredStillGivesTheWheelBack() async throws {
        let fake = FakeReceiver()
        fake.losesWheelReplies = true
        let engine = LogitechEngine(defaults: try testDefaults(), settleDelay: .milliseconds(1))
        engine.attach(id: "usb", productID: 0xc52b, link: fake.link)
        while fake.writes.isEmpty { await Task.yield() }
        engine.stop()
        #expect(fake.writes == [ratchet, factory])
    }

    @Test func aSlotTakenByAnotherDeviceNeverGetsTheOldWheelSetting() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        fake.devices[2] = FakeReceiver.keys
        engine.refresh()
        await engine.settle()
        engine.stop()
        #expect(fake.writes == [ratchet])
    }

    @Test func aMouseMovedToAnotherSlotStillGetsItsSettingBack() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        fake.devices[3] = fake.devices.removeValue(forKey: 2)
        engine.refresh()
        await engine.settle()
        engine.stop()
        #expect(fake.writes == [ratchet, long([3, 0x0d, 0x1d, 2, 10, 0])])
    }

    @Test func aStopDuringPairingClosesTheLockAndRestoresTheFlags() async throws {
        let fake = FakeReceiver(devices: [:])
        let engine = try await engine(fake)
        fake.afterLockOpen = [short(0xff, 0x4a, 0x01)]
        let pairing = Task { await engine.pair() }
        while !fake.writes.contains(short(0xff, 0x80, 0xb2, 0x01, 0x00, 30)) { await Task.yield() }
        engine.stop()
        await pairing.value
        #expect(fake.writes.suffix(2) == [short(0xff, 0x80, 0xb2, 0x02), short(0xff, 0x80, 0x00, 0x00, 0x01, 0x00)])
    }

    @Test func unpluggingTheReceiverEndsThePairing() async throws {
        let fake = FakeReceiver(devices: [:])
        let engine = try await engine(fake)
        fake.afterLockOpen = [short(0xff, 0x4a, 0x01)]
        let pairing = Task { await engine.pair() }
        while !engine.pairing.isRunning { await Task.yield() }
        engine.detach(id: "usb")
        await pairing.value
        #expect(engine.pairing == .idle)
    }

    @Test func sleepingDevicesAreListedOffline() async throws {
        let fake = FakeReceiver()
        fake.devices[2]?.online = false
        let engine = try await engine(fake)
        #expect(engine.devices.last?.batteryText == "asleep or off")
        #expect(fake.writes.isEmpty)
    }

    @Test func aLowBatteryIsReportedOnce() async throws {
        let fake = FakeReceiver()
        fake.devices[2]?.battery = 10
        let engine = LogitechEngine(defaults: try testDefaults(), settleDelay: .milliseconds(1))
        var warned: [String] = []
        engine.onLowBattery = { warned.append($0.name) }
        engine.attach(id: "usb", productID: 0xc52b, link: fake.link)
        await engine.settle()
        engine.refresh()
        await engine.settle()
        #expect(warned == ["MX Master 3"])
    }

    @Test func removingADeviceUnpairsItsSlot() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        await engine.unpair("usb#1")
        await engine.settle()
        #expect(fake.writes.last == short(0xff, 0x80, 0xb2, 0x03, 0x01))
        #expect(engine.devices.map(\.name) == ["MX Master 3"])
    }

    @Test func theBacklightIsSwitchedAndReadBack() async throws {
        let fake = FakeReceiver()
        let engine = try await engine(fake)
        await engine.setBacklight(.on(false), for: "usb#1")
        #expect(engine.devices.first?.backlight?.isOn == false)
        #expect(engine.problem == nil)
    }

    @Test func aBoltReceiverIsOnlyNoted() throws {
        let link = FakeLink()
        let engine = LogitechEngine(defaults: try testDefaults())
        engine.attach(id: "bolt", productID: 0xc548, link: link)
        #expect(engine.hasBoltReceiver)
        #expect(!engine.hasReceiver)
        #expect(link.written.isEmpty)
    }
}
