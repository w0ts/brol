import Foundation
import Testing
@testable import Logitech

private let address: [UInt8] = [0xde, 0xad, 0xbe, 0xef, 0x01, 0x02]
private let mouse = BoltDevice(address: address, authentication: 0x02, type: 2, name: "MX Anywhere 3S")
private let keyboard = BoltDevice(address: address, authentication: 0x01, type: 1, name: "MX Keys")

/// The two reports a found device comes in.
private func found(_ device: BoltDevice, counter: UInt8 = 5) -> [[UInt8]] {
    [
        long([0xff, 0x4f, counter, 0, 0, 0, device.type, 0x34, 0xb0] + device.address + [0, 0, device.authentication]),
        // A name report holds 13 bytes at most.
        long([0xff, 0x4f, counter, 0, 1, UInt8(min(13, device.name.utf8.count))] + Array(device.name.utf8.prefix(13))),
    ]
}

private func passkey(_ digits: String) -> [UInt8] { long([0xff, 0x4d, 0] + Array(digits.utf8)) }
private let pairedInSlot3 = long([0xff, 0x54, 2, 0, 0, 0, 0, 0, 0, 0, 3])

struct BoltNotificationTests {
    private func parse(_ bytes: [UInt8]) -> BoltNotification? { HIDPPReport(bytes: bytes).flatMap(BoltNotification.init) }

    @Test func aFoundDeviceComesInTwoReports() {
        let reports = found(keyboard)
        #expect(parse(reports[0]) == .details(counter: 5, address: address, authentication: 1, type: 1))
        #expect(parse(reports[1]) == .name(counter: 5, "MX Keys"))
    }

    @Test func aNameLongerThanItsReportIsCut() {
        #expect(parse(long([0xff, 0x4f, 5, 0, 1, 200] + Array("MX Anywhere 3".utf8))) == .name(counter: 5, "MX Anywhere 3"))
    }

    @Test func passkeys() {
        #expect(parse(passkey("123456")) == .passkey("123456"))
        #expect(parse(passkey("042")) == .passkey("042"))
        #expect(parse(passkey("12x456")) == .passkey(nil))
        #expect(parse(passkey("")) == .passkey(nil))
    }

    @Test func outcomes() {
        #expect(parse(pairedInSlot3) == .paired(slot: 3))
        #expect(parse(long([0xff, 0x54, 0, 1])) == .error(1))
        #expect(parse(long([0xff, 0x53, 0, 2])) == .error(2))
        #expect(parse(long([0xff, 0x53, 0, 0])) == nil)
        #expect(parse(long([0xff, 0x54, 0, 0])) == nil)
        #expect(parse(long([1, 0x54, 2, 0])) == nil)
    }

    @Test func aPointersPasskeyIsClickedHighestBitFirst() {
        #expect(BoltPasskey(digits: "000005", for: mouse)
            == .click([.left, .left, .left, .left, .left, .left, .left, .right, .left, .right]))
        #expect(BoltPasskey(digits: "012345", for: keyboard) == .type("012345"))
    }
}

struct BoltNameTests {
    /// What a Bolt receiver answers for an MX Anywhere 3S (OpenLogi #1962).
    private let first: [UInt8] = [0x61, 0x01, 14] + Array("MX Anywhere 3".utf8)
    private let second: [UInt8] = [0x61, 0x02] + Array("S".utf8) + Array(repeating: 0, count: 13)

    @Test func aLongNameIsReadInTwoParts() {
        #expect(BoltName.continues(first))
        #expect(BoltName.joining(first, second) == "MX Anywhere 3S")
        #expect(BoltName.joining(first, nil) == "MX Anywhere 3")
        #expect(BoltName.joining(first, first) == "MX Anywhere 3")
    }

    @Test func aWrongLengthIsClamped() {
        #expect(BoltName.joining([0x61, 0x01, 200] + Array("MX Anywhere 3".utf8), nil) == "MX Anywhere 3")
        #expect(BoltName.joining([0x61, 0x01, 0] + Array(repeating: 0, count: 13), nil) == nil)
    }
}

struct BoltPairingMachineTests {
    private func run(_ inputs: [BoltPairingMachine.Input]) -> BoltPairingMachine.Phase {
        inputs.reduce(BoltPairingMachine()) { $0.handling($1) }.phase
    }

    private func finding(_ device: BoltDevice, counter: UInt16 = 1) -> [BoltPairingMachine.Input] {
        [.notification(.name(counter: counter, device.name)),
         .notification(.details(counter: counter, address: device.address, authentication: device.authentication,
                                type: device.type))]
    }

    @Test func aDeviceIsListedOnceHoweverOftenItIsReported() {
        #expect(run([finding(mouse)[0]]) == .discovering([]))
        #expect(run(finding(mouse) + finding(mouse, counter: 2)) == .discovering([mouse]))
    }

    @Test func pickedConfirmedAndPaired() {
        let picked = finding(keyboard) + [.pick(keyboard)]
        #expect(run(picked) == .pairing(keyboard, nil))
        #expect(run(picked + [.notification(.passkey("123456"))]) == .pairing(keyboard, .type("123456")))
        #expect(run(picked + [.notification(.paired(slot: 3))]) == .paired(slot: 3))
    }

    @Test func onlyAListedDeviceCanBePicked() {
        #expect(run([.pick(mouse)]) == .discovering([]))
    }

    @Test func lateReportsDoNotUndoThePick() {
        let other = BoltDevice(address: [1, 2, 3, 4, 5, 6], authentication: 2, type: 2, name: "Other")
        #expect(run(finding(mouse) + [.pick(mouse)] + finding(other, counter: 9)) == .pairing(mouse, nil))
        #expect(run(finding(mouse) + [.pick(mouse), .discoveryExpired]) == .pairing(mouse, nil))
    }

    @Test func failures() {
        let picked = finding(mouse) + [.pick(mouse)]
        #expect(run([.discoveryExpired]) == .failed(.timedOut))
        #expect(run(picked + [.sessionExpired]) == .failed(.timedOut))
        #expect(run(picked + [.notification(.error(1))]) == .failed(.timedOut))
        #expect(run(picked + [.notification(.error(2))]) == .failed(.receiver(2)))
        #expect(run(picked + [.cancel, .notification(.paired(slot: 1))]) == .failed(.cancelled))
        guard case .failed(.communication) = run(picked + [.notification(.passkey(nil))]) else {
            Issue.record("an unreadable passkey was accepted")
            return
        }
    }
}

@MainActor
struct BoltEngineTests {
    private let startDiscovery = short(0xff, 0x80, 0xc0, 30, 1)
    private let stopDiscovery = short(0xff, 0x80, 0xc0, 30, 2)
    private let quietFlags = short(0xff, 0x80, 0x00, 0x00, 0x01, 0x00)
    private let pairingFlags = short(0xff, 0x80, 0x00, 0x00, 0x09, 0x00)

    private func bolt(_ devices: [UInt8: FakeReceiver.Device] = [:]) -> FakeReceiver {
        let fake = FakeReceiver(devices: devices)
        fake.isBolt = true
        return fake
    }

    private func engine(_ fake: FakeReceiver) async throws -> LogitechEngine {
        let suite = "bolt-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        let engine = LogitechEngine(defaults: defaults, settleDelay: .milliseconds(1))
        engine.attach(id: "bolt", productID: 0xc548, link: fake.link)
        await engine.settle()
        return engine
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<10_000 where !condition() { await Task.yield() }
        try #require(condition())
    }

    @Test func itsDevicesAreListedLikeAnyOther() async throws {
        let long = FakeReceiver.Device(name: "MX Anywhere 3S", type: 2, battery: 80)
        let engine = try await engine(bolt([1: FakeReceiver.keys, 4: long]))
        #expect(engine.receivers.map(\.family) == [.bolt])
        #expect(engine.devices.map(\.name) == ["MX Keys", "MX Anywhere 3S"])
        #expect(engine.devices.map(\.kind) == [.keyboard, .mouse])
        #expect(engine.devices.last?.batteryText == "80 %")
    }

    @Test func aLostSecondNamePartKeepsTheFirst() async throws {
        let refused = short(0xff, 0x8f, 0x83, 0xb5, 0x03)
        for answer in [[refused], []] {
            let fake = bolt([4: FakeReceiver.Device(name: "MX Anywhere 3S", type: 2)])
            fake.secondNamePart = answer
            let channel = HIDPPChannel(link: fake.link, timeout: .milliseconds(20))
            let paired = try await BoltReceiver(channel: channel).pairedDevices()
            #expect(paired.map(\.name) == ["MX Anywhere 3"])
        }
    }

    @Test func removingADeviceUnpairsItsSlot() async throws {
        let fake = bolt([1: FakeReceiver.keys])
        let engine = try await engine(fake)
        await engine.unpair("bolt#1")
        await engine.settle()
        #expect(fake.writes.last == long([0xff, 0x82, 0xc1, 3, 1]))
        #expect(engine.devices.isEmpty)
    }

    @Test func aKeyboardIsFoundPickedAndConfirmed() async throws {
        let fake = bolt()
        let engine = try await engine(fake)
        fake.afterDiscovery = found(keyboard)
        fake.afterPick = [passkey("123456")]
        let pairing = Task { await engine.pair(on: "bolt") }
        try await until { if case .discovering([keyboard], _) = engine.pairing { true } else { false } }
        engine.pick(keyboard)
        try await until { engine.pairing == .confirming(keyboard, .type("123456")) }
        fake.link.receive(pairedInSlot3)
        await pairing.value
        #expect(engine.pairing == .paired)
        #expect(fake.writes == [
            pairingFlags, startDiscovery, long([0xff, 0x82, 0xc1, 1, 0] + address + [1, 20]), quietFlags,
        ])
    }

    @Test func aMouseIsPairedWithTenBits() async throws {
        let fake = bolt()
        let engine = try await engine(fake)
        let shown = BoltDevice(address: address, authentication: 2, type: 2, name: "MX Anywhere 3")
        fake.afterDiscovery = found(shown)
        fake.afterPick = [pairedInSlot3]
        let pairing = Task { await engine.pair(on: "bolt") }
        try await until { if case .discovering([shown], _) = engine.pairing { true } else { false } }
        engine.pick(shown)
        await pairing.value
        #expect(engine.pairing == .paired)
        #expect(fake.writes.contains(long([0xff, 0x82, 0xc1, 1, 0] + address + [2, 10])))
    }

    @Test func cancellingEndsTheStepUnderWay() async throws {
        for picks in [false, true] {
            let fake = bolt()
            let engine = try await engine(fake)
            fake.afterDiscovery = found(keyboard)
            let pairing = Task { await engine.pair(on: "bolt") }
            try await until { if case .discovering([keyboard], _) = engine.pairing { true } else { false } }
            if picks { engine.pick(keyboard) }
            engine.cancelPairing()
            await pairing.value
            #expect(engine.pairing == .idle)
            #expect(fake.writes.contains(picks ? long([0xff, 0x82, 0xc1, 2]) : stopDiscovery))
            #expect(fake.writes.contains(quietFlags))
        }
    }

    @Test func aFullReceiverSaysSo() async throws {
        let fake = bolt()
        let engine = try await engine(fake)
        fake.afterDiscovery = found(keyboard)
        fake.pickError = 0x05
        let pairing = Task { await engine.pair(on: "bolt") }
        try await until { if case .discovering([keyboard], _) = engine.pairing { true } else { false } }
        engine.pick(keyboard)
        await pairing.value
        #expect(engine.pairing == .failed(LogitechEngine.message(for: .receiverFull)))
    }

    @Test func aStopWhileLookingEndsTheSearchAndRestoresTheFlags() async throws {
        let fake = bolt()
        let engine = try await engine(fake)
        let pairing = Task { await engine.pair(on: "bolt") }
        try await until { if case .discovering = engine.pairing { true } else { false } }
        engine.stop()
        await pairing.value
        #expect(fake.writes.suffix(2) == [stopDiscovery, quietFlags])
    }

    @Test func eachReceiverIsPairedOnItsOwn() async throws {
        let fake = bolt(), unifying = FakeReceiver(devices: [:])
        let engine = try await engine(fake)
        engine.attach(id: "usb", productID: 0xc52b, link: unifying.link)
        await engine.settle()
        #expect(engine.receivers.map(\.family) == [.bolt, .unifying])
        unifying.afterLockOpen = [short(0xff, 0x4a, 0x01), short(1, 0x41, 0x04, 0x41), short(0xff, 0x4a, 0x00)]
        await engine.pair(on: "usb")
        #expect(engine.pairing == .paired)
        #expect(engine.pairingLink == "usb")
        #expect(fake.writes.isEmpty)
    }
}
