import AppKit
@testable import Monitor
import Testing

struct MenuBarImageTests {
    private static func reading(app: Double, gpu: Double? = 0.3, battery: Reading.Battery? = nil) -> Reading {
        Reading(cpu: .init(user: 0.2, system: 0.1, cores: []), gpu: .init(load: gpu),
                memory: .init(app: app, wired: 0.1, compressed: 0.1), battery: battery)
    }

    /// A new image makes the menu bar draw again, so changes too small to see must not make one.
    @Test func onlyVisibleChangesMakeANewImage() {
        #expect(MenuBarImage(Self.reading(app: 0.4)) == MenuBarImage(Self.reading(app: 0.4001)))
        #expect(MenuBarImage(Self.reading(app: 0.4)) != MenuBarImage(Self.reading(app: 0.5)))
    }

    @Test func theSecondBarIsTheGPU() {
        #expect(MenuBarImage(Self.reading(app: 0.4, gpu: 0.3)) != MenuBarImage(Self.reading(app: 0.4, gpu: 0.6)))
        #expect(Wording.menuBar(Self.reading(app: 0.4, gpu: 0.3)) == "CPU 30%, GPU 30%, memory 60%")
        #expect(Wording.menuBar(Self.reading(app: 0.4, gpu: nil)) == "CPU 30%, memory 60%")
    }

    /// From nothing read yet to more than full: it draws, and only the battery adds to its width.
    @Test(arguments: [0, 0.4, 0.8, 1.5]) func everyLevelDraws(app: Double) {
        let plain = MenuBarImage(Self.reading(app: app)).image()
        let withBattery = MenuBarImage(Self.reading(app: app, battery: .init(level: 0.5, state: .charging))).image()
        #expect(plain.size == MenuBarImage(nil).image().size)
        #expect(withBattery.size.width > plain.size.width)
        #expect(withBattery.tiffRepresentation != nil)
    }
}
