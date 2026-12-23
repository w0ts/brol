import Testing
@testable import Logitech

struct FramingTests {
    @Test func reportsArePaddedToTheirLength() {
        #expect(HIDPPReport.short(device: 0xff, subID: 0x81, address: 0x02).bytes == [0x10, 0xff, 0x81, 0x02, 0, 0, 0])
        #expect(HIDPPReport.long(device: 1, subID: 7, address: 0x0d, params: [1]).bytes.count == 20)
    }

    @Test func otherReportsAreNotHIDPP() {
        #expect(HIDPPReport(bytes: [0x01, 0, 0, 4, 0, 0, 0, 0]) == nil)
        #expect(HIDPPReport(bytes: [0x11, 1, 2, 3]) == nil)
        #expect(HIDPPReport(bytes: []) == nil)
    }

    @Test func repliesMatchOnlyTheirRequest() throws {
        let request = HIDPPReport.long(device: 2, subID: 7, address: 0x0d)
        let answer = try #require(HIDPPReport(bytes: long([2, 7, 0x0d, 100])))
        let otherDevice = try #require(HIDPPReport(bytes: long([1, 7, 0x0d])))
        let otherProgram = try #require(HIDPPReport(bytes: long([2, 7, 0x02])))
        #expect(HIDPPReply.matching(answer, to: request) == .answer)
        #expect(HIDPPReply.matching(otherDevice, to: request) == nil)
        #expect(HIDPPReply.matching(otherProgram, to: request) == nil)
    }

    @Test func errorRepliesCarryTheirCode() throws {
        let ping = HIDPPReport.long(device: 2, subID: 0, address: 0x1d)
        let asleep = try #require(HIDPPReport(bytes: short(2, 0x8f, 0x00, 0x1d, 0x09)))
        let refused = try #require(HIDPPReport(bytes: long([2, 0xff, 0x00, 0x1d, 0x07])))
        #expect(HIDPPReply.matching(asleep, to: ping) == .failure(.register(0x09)))
        #expect(HIDPPReply.matching(refused, to: ping) == .failure(.feature(0x07)))
        #expect(HIDPPError.register(0x09).meansUnreachable)
        #expect(!HIDPPError.feature(0x07).meansUnreachable)
    }

    @Test func subRegisterReadsAreToldApartByTheirEcho() throws {
        let request = HIDPPReport.short(device: 0xff, subID: 0x83, address: 0xb5, params: [0x41])
        let other = try #require(HIDPPReport(bytes: long([0xff, 0x83, 0xb5, 0x40])))
        #expect(HIDPPReply.matching(other, to: request) == nil)
    }
}

@MainActor
struct ChannelTests {
    @Test func unaskedReportsGoToObservers() async throws {
        let link = FakeLink()
        let channel = HIDPPChannel(link: link)
        var seen: [ReceiverNotification] = []
        _ = channel.observe { if let note = ReceiverNotification($0) { seen.append(note) } }
        link.answer = { _ in [short(2, 0x41, 0x04, 0x42), short(0xff, 0x81, 0x02, 0, 2)] }
        let reply = try await channel.request(.short(device: 0xff, subID: 0x81, address: 0x02))
        #expect(reply.params[1] == 2)
        #expect(seen == [.connection(slot: 2, established: false)])
    }

    @Test func silenceTimesOut() async {
        let channel = HIDPPChannel(link: FakeLink(), timeout: .milliseconds(10))
        await #expect(throws: HIDPPError.timeout) {
            try await channel.request(.long(device: 1, subID: 0, address: 0x1d))
        }
    }

    @Test func closingFailsWhatIsWaiting() async {
        let channel = HIDPPChannel(link: FakeLink())
        let waiting = Task { try await channel.request(.long(device: 1, subID: 0, address: 0x1d)) }
        await Task.yield()
        channel.close()
        await #expect(throws: HIDPPError.closed) { try await waiting.value }
    }
}

@MainActor
struct DeviceProtocolTests {
    @Test func thePairingTableIsReadWithoutWakingAnything() async throws {
        let fake = FakeReceiver()
        fake.devices[1]?.online = false
        let receiver = UnifyingReceiver(channel: HIDPPChannel(link: fake.link))
        let paired = try await receiver.pairedDevices()
        #expect(paired.map(\.name) == ["MX Keys", "MX Master 3"])
        #expect(paired.map(\.kind) == [.keyboard, .mouse])
        #expect(paired.first?.wirelessPID == 0x408a)
        #expect(try await receiver.serial() == "B1E998E9")
        #expect(fake.writes.isEmpty)
    }

    @Test func batteryFeatures() {
        #expect(BatteryReading.level([100, 50, 0]) == BatteryReading(percent: 100, charging: false))
        #expect(BatteryReading.level([0, 0, 1]) == BatteryReading(percent: nil, charging: true))
        #expect(BatteryReading.unified([0, 2, 0]) == BatteryReading(percent: 20, charging: false))
        #expect(BatteryReading.unified([73, 8, 2]) == BatteryReading(percent: 73, charging: true))
    }

    @Test func theMXKeysBacklightCanOnlyBeSwitched() {
        let state = BacklightState(config: [0x01, 0x05, 0x05] + Array(repeating: 0, count: 13), info: [8, 2, 2], version: 1)
        #expect(state.isOn)
        #expect(!state.supportsLevel)
        #expect(!state.supportsAutomatic)
        #expect(state.request(for: .on(false)) == [0x00, 0x05, 0xff, 0x00] + Array(repeating: 0, count: 8))
        #expect(state.request(for: .on(true)).prefix(3) == [0x01, 0x05, 0xff])
    }

    @Test func aBacklightWithLevelsIsSetToManual() {
        // Automatic mode (1 << 3), auto and permanent manual supported, level 4, four durations.
        let config: [UInt8] = [1, 0x0d, 0x28, 0, 0, 4, 1, 0, 2, 0, 3, 0, 5, 4, 0, 0]
        let state = BacklightState(config: config, info: [8, 3, 2], version: 3)
        #expect(state.isAutomatic)
        #expect(state.supportsLevel)
        #expect(state.level == 3)
        #expect(state.request(for: .level(6)) == [1, 0x1d, 0xff, 6, 1, 0, 2, 0, 3, 0, 5, 4])
        #expect(state.request(for: .level(99))[3] == 7)
        #expect(state.request(for: .automatic(false))[3] == 3)
        #expect(state.request(for: .automatic(true))[1] == 0x0d)
    }

    @Test func ratchetIsWrittenOnceAndGivenBack() {
        let factory = WheelState(mode: 2, autoDisengage: 10)
        let first = RatchetStep.deciding(current: factory, keep: true, original: nil)
        #expect(first == RatchetStep(write: .alwaysRatchet, original: factory))
        let again = RatchetStep.deciding(current: .alwaysRatchet, keep: true, original: factory)
        #expect(again == RatchetStep(write: nil, original: factory))
        let off = RatchetStep.deciding(current: .alwaysRatchet, keep: false, original: factory)
        #expect(off == RatchetStep(write: factory, original: nil))
        let untouched = RatchetStep.deciding(current: factory, keep: false, original: nil)
        #expect(untouched == RatchetStep(write: nil, original: nil))
    }

    @Test func freeSpinIsPutBackToRatchet() {
        let spinning = WheelState(mode: 1, autoDisengage: 0xff)
        #expect(RatchetStep.deciding(current: spinning, keep: true, original: nil).write == .alwaysRatchet)
    }
}
