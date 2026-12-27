@testable import Monitor
import Testing

struct BatteryTests {
    @Test(arguments: [(5, "0:05"), (60, "1:00"), (161, "2:41"), (725, "12:05")])
    func durationInHoursAndMinutes(minutes: Int, text: String) {
        #expect(Wording.duration(minutes: minutes) == text)
    }

    @Test func theMenuBarShowsTheTimeOrElseTheLevel() {
        #expect(Wording.batteryTitle(.init(level: 0.5, state: .onBattery, minutes: 161)) == "2:41")
        #expect(Wording.batteryTitle(.init(level: 0.5, state: .charging, minutes: 40)) == "0:40")
        #expect(Wording.batteryTitle(.init(level: 0.5, state: .onBattery)) == "50%")
        #expect(Wording.batteryTitle(.init(level: 0.79, state: .notCharging)) == "79%")
    }

    @Test func powerIntoTheBatteryIsCharging() {
        let late = Reading.Battery(level: 0.08, state: .notCharging)
        #expect(late.charging(at: 55) == .init(level: 0.08, state: .charging))
        #expect(late.charging(at: 0.3) == late)
        #expect(late.charging(at: -10) == late)
        #expect(late.charging(at: nil) == late)
        let onBattery = Reading.Battery(level: 0.5, state: .onBattery, minutes: 161)
        #expect(onBattery.charging(at: 55) == onBattery)
    }

    @Test func thePanelSaysWhatTheTimeMeans() {
        #expect(Wording.batteryDetail(.init(level: 0.5, state: .onBattery, minutes: 161)) == "50% · On Battery · 2:41 left")
        #expect(Wording.batteryDetail(.init(level: 0.5, state: .charging, minutes: 40)) == "50% · Charging · 0:40 until full")
        #expect(Wording.batteryDetail(.init(level: 0.79, state: .notCharging)) == "79% · Not Charging")
    }
}
