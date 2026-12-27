import Foundation
@testable import Monitor
import Testing

struct CalculationsTests {
    @Test func shareCountsNiceAsUser() {
        let before = CoreTicks(user: 100, system: 100, idle: 100, nice: 0)
        let after = CoreTicks(user: 120, system: 110, idle: 160, nice: 10)
        #expect(after.share(since: before) == .init(user: 0.3, system: 0.1))
    }

    @Test func shareSurvivesAWrappedCounter() {
        let before = CoreTicks(user: .max - 4, system: 0, idle: 0, nice: 0)
        let after = CoreTicks(user: 5, system: 0, idle: 10, nice: 0)
        #expect(after.share(since: before).user == 0.5)
    }

    @Test func shareWithoutTimeIsZero() {
        let same = CoreTicks(user: 1, system: 1, idle: 1, nice: 1)
        #expect(same.share(since: same).load == 0)
    }

    @Test func ratesArePerSecond() {
        let before = ByteCount(up: 1_000, down: 0, time: 10)
        #expect(ByteCount(up: 3_000, down: 500, time: 12).rates(since: before) == .init(up: 1_000, down: 250))
    }

    @Test func noRatesWhenACounterWentBackOrNoTimePassed() {
        let before = ByteCount(up: 1_000, down: 0, time: 10)
        #expect(ByteCount(up: 900, down: 500, time: 12).rates(since: before) == nil)
        #expect(ByteCount(up: 1_100, down: 500, time: 10).rates(since: before) == nil)
    }

    @Test func clockTableReadsKilohertzAndHertz() {
        // 1 020 000 kHz of an M4's efficiency cores; 0 and 338 000 000 Hz of its GPU.
        #expect(Clocks.table(Data([0x60, 0x90, 0x0f, 0, 0x16, 3, 0, 0])) == [1.02])
        #expect(Clocks.table(Data([0, 0, 0, 0, 1, 0, 0, 0, 0x80, 0x78, 0x25, 0x14, 0x2a, 3, 0, 0])) == [0.338])
        #expect(Clocks.table(Data([1, 2, 3])).isEmpty)
    }

    @Test func clockIsTheMeanOverBusyTime() throws {
        let residency = Residency(states: [("DOWN", 50), ("IDLE", 50), ("V0P1", 30), ("V1P0", 10)])
        let clock = try #require(residency.clock([1, 3]))
        #expect(clock.busy == 40)
        #expect(clock.gigahertz == 1.5)
    }

    @Test func loadIsThePartOfTheTimeNotIdle() {
        #expect(Residency(states: [("OFF", 75), ("P1", 20), ("P2", 5)]).load == 0.25)
        #expect(Residency(states: []).load == nil)
    }

    @Test func noClockForAnUnknownTableOrAnIdleCore() {
        #expect(Residency(states: [("IDLE", 1), ("V0P0", 9)]).clock([1, 2]) == nil)
        #expect(Residency(states: [("IDLE", 1), ("V0P0", 0)]).clock([1]) == nil)
    }

    @Test func coresCountForTheirBusyTime() {
        #expect(Clocks.mean([(busy: 3, gigahertz: 4), (busy: 1, gigahertz: 2)]) == 3.5)
        #expect(Clocks.mean([]) == nil)
    }

    @Test func sleepingSensorsAreLeftOut() {
        #expect(Temperatures.mean([1.9, 60, 80]) == 70)
        #expect(Temperatures.mean([1.5, 0]) == nil)
    }

    @Test func fanLevelIsThePartOfTheMaximum() {
        #expect(Fans.level(speed: 3_000, idle: 1_000, maximum: 5_000) == 0.5)
        #expect(Fans.level(speed: 1_326, idle: 1_350, maximum: 5_777) == 0)
        #expect(Fans.level(speed: 0, idle: 0, maximum: 0) == nil)
    }

    @Test func historyKeepsTheNewest() {
        var reading = Reading(cpu: .init(user: 0, system: 0, cores: []), gpu: .init(), memory: .init(app: 0, wired: 0, compressed: 0))
        let history = (0...History.length).reduce(History()) { history, index in
            reading.cpu.user = Double(index)
            return history.adding(reading)
        }
        #expect(history.cpu.count == History.length)
        #expect(history.cpu.last?.user == Double(History.length))
        #expect(history.disk.isEmpty)
    }

    /// On the Mac itself: what every Apple silicon Mac must give.
    @Test func samplerReadsThisMac() async throws {
        let sampler = Sampler()
        #expect(await sampler.read(detailed: true) == nil)
        try await Task.sleep(for: .milliseconds(200))
        let reading = try #require(await sampler.read(detailed: true)).reading
        #expect(reading.cpu.cores.count == ProcessInfo.processInfo.processorCount)
        #expect((0...1.001).contains(reading.cpu.user + reading.cpu.system))
        #expect((0.01...1).contains(reading.memory.used))
        #expect(reading.disk != nil)
    }

    @Test func aLookTooSoonKeepsTheLoads() async throws {
        let sampler = Sampler()
        _ = await sampler.read(detailed: false)
        try await Task.sleep(for: .milliseconds(200))
        let first = try #require(await sampler.read(detailed: false))
        let second = try #require(await sampler.read(detailed: true))
        #expect(first.isNew)
        #expect(!second.isNew)
        #expect(second.reading.cpu.cores == first.reading.cpu.cores)
    }

    @Test func clusterTablesGoFromSlowToFast() {
        #expect(Clocks.tables(ofClusters: Data([5, 2, 0, 0, 0, 0, 0, 0, 1, 1, 0, 0, 0, 0, 0, 0, 9])) == [1, 5])
        #expect(Clocks.tables(ofClusters: Data()).isEmpty)
    }

    @Test func adapterVoltsOnlyWithAnAdapter() {
        #expect(Adapter.volts(11.858) == 11.858)
        #expect(Adapter.volts(4.7) == 4.7)
        #expect(Adapter.volts(0.02) == nil)
        #expect(Adapter.volts(nil) == nil)
    }

    @Test func controllerMessageHasItsSize() {
        #expect(SMC.messageSize == 80)
    }
}
