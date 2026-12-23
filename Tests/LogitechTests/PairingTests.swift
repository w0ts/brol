import Testing
@testable import Logitech

struct PairingMachineTests {
    private func run(_ inputs: [PairingMachine.Input]) -> PairingMachine.Phase {
        inputs.reduce(PairingMachine()) { $0.handling($1) }.phase
    }

    private let opened = PairingMachine.Input.notification(.lock(open: true, error: 0))
    private let closed = PairingMachine.Input.notification(.lock(open: false, error: 0))

    private func connection(_ established: Bool) -> PairingMachine.Input {
        .notification(.connection(slot: 2, established: established))
    }

    @Test func aDeviceWithItsLinkUpIsPaired() {
        #expect(run([opened, connection(true)]) == .paired(slot: 2))
    }

    /// Seen on a c52b receiver with MX Keys (OpenLogi 652aa305).
    @Test func aDeviceAnnouncedBeforeItsLinkIsUpCountsOnACleanClose() {
        #expect(run([opened, connection(false)]) == .searching(announced: 2))
        #expect(run([opened, connection(false), closed]) == .paired(slot: 2))
    }

    @Test func anOfflineAnnouncementDoesNotHideAFailedLock() {
        let failed = PairingMachine.Input.notification(.lock(open: false, error: 1))
        #expect(run([opened, connection(false), failed]) == .failed(.timedOut))
    }

    @Test func aCleanCloseWithoutADeviceIsATimeout() {
        #expect(run([opened, closed]) == .failed(.timedOut))
    }

    @Test func connectionsBeforeTheLockIsOpenAreIgnored() {
        #expect(run([connection(true)]) == .opening)
    }

    @Test func aKnownDeviceWakingUpIsNotAPairing() {
        let machine = PairingMachine(known: [2]).handling(opened).handling(connection(true))
        #expect(machine.phase == .searching(announced: 2))
        let expired = PairingMachine.Input.notification(.lock(open: false, error: 1))
        #expect(machine.handling(expired).phase == .failed(.timedOut))
        #expect(machine.handling(.notification(.connection(slot: 3, established: true))).phase == .paired(slot: 3))
    }

    @Test func theLockMustBeConfirmed() {
        #expect(run([.lockConfirmationExpired]) == .failed(.lockNotOpened))
        #expect(run([closed]) == .failed(.lockNotOpened))
        #expect(run([opened, .lockConfirmationExpired]) == .searching(announced: nil))
    }

    @Test func errorsCancelAndTimeout() {
        #expect(run([.notification(.lock(open: true, error: 3))]) == .failed(.receiverFull))
        #expect(run([opened, .cancel]) == .failed(.cancelled))
        #expect(run([opened, .sessionExpired]) == .failed(.timedOut))
        #expect(run([opened, connection(true), .cancel]) == .paired(slot: 2))
    }
}

@MainActor
struct PairingSessionTests {
    private let opened = short(0xff, 0x4a, 0x01)
    private let closed = short(0xff, 0x4a, 0x00)

    private func session(_ fake: FakeReceiver, timing: PairingSession.Timing = .init()) -> PairingSession {
        PairingSession(receiver: UnifyingReceiver(channel: HIDPPChannel(link: fake.link)), timing: timing)
    }

    @Test func pairingOpensTheLockAndKeepsArrivalNotificationsOn() async {
        let fake = FakeReceiver(devices: [:])
        fake.afterLockOpen = [opened, short(1, 0x41, 0x04, 0x41), closed]
        var searching = 0
        let outcome = await session(fake).run { searching += 1 }
        #expect(outcome == .paired(slot: 1))
        #expect(searching == 1)
        #expect(fake.writes == [
            short(0xff, 0x80, 0x00, 0x00, 0x09, 0x00),
            short(0xff, 0x80, 0xb2, 0x01, 0x00, 30),
            short(0xff, 0x80, 0x00, 0x00, 0x01, 0x00),
        ])
    }

    @Test func cancellingClosesTheLock() async {
        let fake = FakeReceiver(devices: [:])
        fake.afterLockOpen = [opened]
        let session = session(fake)
        let outcome = await session.run { session.cancel() }
        #expect(outcome == .failed(.cancelled))
        #expect(fake.writes.contains(short(0xff, 0x80, 0xb2, 0x02)))
    }

    @Test func aReceiverThatNeverConfirmsFails() async {
        let fake = FakeReceiver(devices: [:])
        let timing = PairingSession.Timing(lockConfirmation: .milliseconds(10))
        #expect(await session(fake, timing: timing).run() == .failed(.lockNotOpened))
    }

    @Test func aFullReceiverSaysSo() async {
        let fake = FakeReceiver()
        fake.lockOpenError = 0x05
        #expect(await session(fake).run() == .failed(.receiverFull))
    }

    @Test func aSilentReceiverIsNotWrittenTo() async {
        let link = FakeLink()
        let receiver = UnifyingReceiver(channel: HIDPPChannel(link: link, timeout: .milliseconds(10)))
        let outcome = await PairingSession(receiver: receiver).run()
        guard case .failed(.communication) = outcome else {
            Issue.record("\(outcome)")
            return
        }
        #expect(link.written.count == 1)
    }
}
