import AppKit
@testable import Monitor
import Testing

struct MenuBarImageTests {
    private static func reading(app: Double, gpu: Double? = 0.3) -> Reading {
        Reading(cpu: .init(user: 0.2, system: 0.1, cores: []), gpu: .init(load: gpu),
                memory: .init(app: app, wired: 0.1, compressed: 0.1))
    }

    /// A new image makes the menu bar draw again, so changes too small to see must not make one.
    @Test func onlyVisibleChangesMakeANewImage() {
        #expect(MenuBarImage(Self.reading(app: 0.4)) == MenuBarImage(Self.reading(app: 0.4001)))
        #expect(MenuBarImage(Self.reading(app: 0.4)) != MenuBarImage(Self.reading(app: 0.5)))
    }

    @Test func aStepIsNotDrawnButTwoAre() {
        func image(_ gpu: Double) -> MenuBarImage { MenuBarImage(Self.reading(app: 0.4, gpu: gpu)) }
        // A step is 1/32 of a bar.
        #expect(image(0.5).looksLike(image(0.5 + 1.0 / 32)))
        #expect(!image(0.5).looksLike(image(0.5 + 2.0 / 32)))
        #expect(!MenuBarImage(Self.reading(app: 0.4)).looksLike(MenuBarImage(Self.reading(app: 0.45))))
    }

    @Test func theSecondBarIsTheGPU() {
        #expect(MenuBarImage(Self.reading(app: 0.4, gpu: 0.3)) != MenuBarImage(Self.reading(app: 0.4, gpu: 0.6)))
        #expect(Wording.menuBar(Self.reading(app: 0.4, gpu: 0.3)) == "CPU 30%, GPU 30%, memory 60%")
        #expect(Wording.menuBar(Self.reading(app: 0.4, gpu: nil)) == "CPU 30%, memory 60%")
    }

    /// From nothing read yet to more than full.
    @Test(arguments: [0, 0.4, 0.8, 1.5]) func everyLevelDraws(level: Double) {
        let gauges = MenuBarImage(Self.reading(app: level)).image()
        #expect(gauges.size == MenuBarImage(nil).image().size)
        #expect(gauges.tiffRepresentation != nil)
        #expect(BatteryImage(.init(level: level, state: .charging)).image().tiffRepresentation != nil)
    }

    @Test func theBatteryIsDrawnAgainWhenItsLookChanges() {
        func image(_ level: Double, _ state: Reading.Battery.State, minutes: Int? = nil) -> BatteryImage {
            BatteryImage(.init(level: level, state: state, minutes: minutes))
        }
        #expect(image(0.5, .onBattery, minutes: 60) == image(0.501, .onBattery, minutes: 59))
        #expect(image(0.5, .onBattery) != image(0.5, .charging))
        #expect(image(0.5, .onBattery) != image(0.3, .onBattery))
    }
}
