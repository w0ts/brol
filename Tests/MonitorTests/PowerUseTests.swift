import CoreGraphics
@testable import Monitor
import Testing

struct PowerUseTests {
    private static let look = ["CPU": 2.0, "Graphics": 0.5, "Neural Engine": 0.25, "Memory": 0.75, "Memory Controller": 0.75, "Display": 1,
                               "Whole Chip": 6.25, "Total Power": 99, "Power Adapter": 0, "Battery": -16]
    private static let phone = Details.Port(id: 3, name: "Right", device: "Phone", watts: 1), empty = Details.Port(id: 1, name: "Left", device: nil, watts: nil)

    private func sum(_ power: PowerUse) -> Double {
        power.parts.reduce(0) { $0 + $1.watts } + power.ports.reduce(0) { $0 + ($1.watts ?? 0) } + (power.rest ?? 0)
    }

    @Test func onBatteryEverythingComesFromIt() {
        let power = PowerUse(looks: [Self.look], ports: [Self.empty, Self.phone])
        #expect(power.adapter == nil)
        #expect(power.battery == -16)
        #expect(power.total == 16)
        #expect(power.own == 15)
        #expect(power.ports == [Self.phone])
        #expect(power.parts.map(\.id) == ["CPU", "Graphics", "Memory", "Display"])
        #expect(power.parts[2].watts == 1.5)
    }

    /// Its line is the sum of what it unfolds into; USB is not in the rest.
    @Test func theCPUUnfolds() {
        let power = PowerUse(looks: [Self.look], ports: [Self.phone])
        #expect(power.chip == [.init(id: "Cores", watts: 2), .init(id: "Neural Engine", watts: 0.25), .init(id: "Rest of the Chip", watts: 2)])
        #expect(power.parts.first == .init(id: "CPU", watts: 4.25))
        #expect(power.rest == 7.75)
        #expect(sum(power) == 16)
    }

    /// The two groups of performance cores of an M4 Max are one line.
    @Test func theCoresByType() {
        let types = PowerUse.byCoreType([0.5, 1, 0.5])
        #expect(types == ["Efficiency Cores": 0.5, "Performance Cores": 1.5])
        #expect(PowerUse.byCoreType([]).isEmpty)
        let power = PowerUse(looks: [Self.look.merging(types) { $1 }], ports: [Self.phone])
        #expect(power.chip.map(\.id) == ["Efficiency Cores", "Performance Cores", "Neural Engine", "Rest of the Chip"])
        #expect(power.parts.first == .init(id: "CPU", watts: 4.25))
        #expect(sum(power) == 16)
    }

    /// macOS tells the power up to a minute later.
    @Test func aDeviceShowsAsSoonAsItIsPluggedIn() {
        let camera = Details.Port(id: 2, name: "Left Front", device: "Camera", watts: nil)
        let power = PowerUse(looks: [Self.look], ports: [Self.empty, camera])
        #expect(power.ports == [camera])
        #expect(power.own == 16)
    }

    @Test func whatChargesTheBatteryIsNotUsedByTheMac() {
        let power = PowerUse(looks: [Self.look.merging(["Power Adapter": 68, "Battery": 52]) { $1 }], ports: [Self.phone])
        #expect(power.adapter == 68)
        #expect(power.total == 16)
        #expect(sum(power) == 16)
    }

    @Test func aWeakAdapterAndTheBatteryTogether() {
        #expect(PowerUse(looks: [Self.look.merging(["Power Adapter": 10, "Battery": -6]) { $1 }], ports: []).total == 16)
    }

    @Test func looksAreAveraged() {
        #expect(PowerUse(looks: [Self.look, Self.look.merging(["Battery": -20]) { $1 }], ports: []).total == 18)
    }

    /// Measured on an M4 Max: the chip's sensor shows a load a second after the counters.
    @Test func theChipIsComparedWithTheCountersOfItsOwnSecond() {
        let calm = Self.look, busy = Self.look.merging(["CPU": 12, "Battery": -30]) { $1 }
        let seen = [calm, busy.merging(["Whole Chip": 6.25]) { $1 }, calm.merging(["Whole Chip": 16.25]) { $1 }, calm]
        let looks = seen.reduce([]) { PowerUse.adding($1, to: $0) }
        #expect(looks.map { $0["Whole Chip"] } == [6.25, 16.25, 6.25, nil])
        #expect(PowerUse(looks: looks, ports: []).chip[2] == .init(id: "Rest of the Chip", watts: 2))
        #expect((0..<PowerUse.looks + 3).reduce([]) { looks, _ in PowerUse.adding(calm, to: looks) }.count == PowerUse.looks)
    }

    /// Sensors that do not change together can give more parts than total.
    @Test func nothingIsNegative() {
        let power = PowerUse(looks: [Self.look.merging(["Battery": -3, "Whole Chip": 1]) { $1 }], ports: [])
        #expect(power.rest == 0)
        #expect(power.chip.last?.watts == 0)
    }

    @Test func aMacWithoutABattery() {
        let power = PowerUse(looks: [["CPU": 5, "Total Power": 20, "Power Adapter": 21]], ports: [])
        #expect(power.battery == nil)
        #expect(power.total == 20)
        #expect(power.chip == [.init(id: "Cores", watts: 5)])
        #expect(power.rest == 15)
    }

    /// As on a macOS that moved the counter: no 0 W, and no rest that hides it.
    @Test func aCPUWithoutACounterIsLeftOut() {
        let power = PowerUse(looks: [["CPU": 0, "Display": 12, "Total Power": 40]], ports: [])
        #expect(power.parts.map(\.id) == ["Display"])
        #expect(power.chip.isEmpty)
        #expect(power.rest == nil)
        #expect(PowerUse(looks: [], ports: []).total == nil)
    }

    @Test func thePlaceholderHasTheSameLines() {
        let real = PowerUse(looks: [Self.look.merging(PowerUse.byCoreType([1, 1])) { $1 }], ports: [Self.phone])
        let empty = PowerUse.placeholder(sensors: ["Power Adapter": 83, "Battery": 55, "Display": 3], ports: [Self.phone])
        #expect(empty.parts.map(\.id) == real.parts.map(\.id))
        #expect(empty.chip.map(\.id) == real.chip.map(\.id))
        #expect(empty.rest != nil)
        // What flows is known before the rest.
        #expect(empty.adapter == 83)
        #expect(empty.battery == 55)
        #expect(empty.own == 27)
    }

    // MARK: Arrows

    @Test func theTipIsWhereThePowerGoes() {
        let left = FlowRoute(points: [CGPoint(x: 30, y: 10), CGPoint(x: 0, y: 10)])
        #expect(left.tip.boundingRect.minX == 0)
        #expect(left.tip.boundingRect.width == FlowRoute.tipLength)
        #expect(left.shaft.boundingRect.minX > 0)
        #expect(FlowRoute(points: []).tip.isEmpty)
    }

    @Test func morePowerIsThicker() {
        #expect(FlowRoute.thickness(of: 1) < FlowRoute.thickness(of: 30))
        #expect(FlowRoute.thickness(of: 60) == FlowRoute.thickness(of: 140))
    }
}
