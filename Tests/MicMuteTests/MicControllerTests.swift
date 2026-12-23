import Testing
@testable import MicMute

private final class MemoryStore: MicStateStore {
    var saved = MicState()
    func load() -> MicState { saved }
    func save(_ state: MicState) { saved = state }
}

private func controller(_ system: FakeAudioInput, _ store: MemoryStore = MemoryStore()) -> MicController {
    let controller = MicController(system: system, store: store)
    controller.start()
    return controller
}

struct MicControllerTests {
    @Test func togglesEveryRealInputDevice() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute()), (device("usb"), withMute())])
        let mic = controller(system)
        #expect(mic.status == .live)
        mic.toggle()
        #expect(mic.status == .muted)
        #expect(system.levels["built"]?.mute == true && system.levels["usb"]?.mute == true)
        #expect(system.levels["built"]?.volumes == [0: 0.6])
        mic.toggle()
        #expect(mic.status == .live)
        #expect(system.levels["built"]?.mute == false && system.levels["usb"]?.mute == false)
    }

    @Test func fallsBackToVolumeZeroAndRestoresEachChannel() {
        let system = FakeAudioInput([(device("usb", isDefault: true), volumeOnly([1: 0.4, 2: 0.9]))])
        let mic = controller(system)
        mic.toggle()
        #expect(system.levels["usb"]?.volumes == [1: 0, 2: 0])
        #expect(mic.status == .muted)
        mic.toggle()
        #expect(system.levels["usb"]?.volumes == [1: 0.4, 2: 0.9])
    }

    @Test func fallsBackToVolumeWhenTheMutePropertyDoesNothing() {
        let system = FakeAudioInput([(device("odd", isDefault: true), withMute(volume: 0.5))])
        system.muteIgnored = ["odd"]
        let mic = controller(system)
        mic.toggle()
        #expect(system.levels["odd"]?.volumes == [0: 0])
        #expect(mic.status == .muted)
        mic.toggle()
        #expect(system.levels["odd"]?.volumes == [0: 0.5])
    }

    @Test func reportsADeviceItCannotMute() {
        let system = FakeAudioInput([
            (device("built", isDefault: true), withMute()),
            (device("phone"), DeviceLevel(mute: nil, volumes: [:]))
        ])
        let mic = controller(system)
        mic.toggle()
        // Idle and not the default: nothing is being heard through it, so the mic counts as muted.
        #expect(mic.status == .muted)
        #expect(mic.unmutable == ["PHONE"])
        system.setRunning("phone")
        #expect(mic.status == .partlyMuted(["PHONE"]))
        system.setRunning("phone", false)
        system.makeDefault("phone")
        mic.devicesChanged()
        #expect(mic.status == .partlyMuted(["PHONE"]))
        mic.toggle()
        #expect(mic.status == .live)
    }

    @Test func leavesVirtualDevicesAloneUnlessDefault() {
        let system = FakeAudioInput([
            (device("built", isDefault: true), withMute()),
            (device("loopback", isVirtual: true), withMute())
        ])
        let mic = controller(system)
        mic.toggle()
        #expect(system.levels["loopback"]?.mute == false)
        system.makeDefault("loopback")
        mic.devicesChanged()
        #expect(system.levels["loopback"]?.mute == true)
        mic.toggle()
        #expect(system.levels["loopback"]?.mute == false && system.levels["built"]?.mute == false)
    }

    @Test func mutesADeviceThatAppearsWhileMuted() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.toggle()
        system.add(device("airpods"), volumeOnly([0: 0.8]))
        system.makeDefault("airpods")
        mic.devicesChanged()
        #expect(system.levels["airpods"]?.volumes == [0: 0])
        #expect(mic.status == .muted)
    }

    @Test func mutesAgainWhenSomethingElseRaisesTheVolume() {
        let system = FakeAudioInput([(device("usb", isDefault: true), volumeOnly([0: 0.7]))])
        let mic = controller(system)
        mic.toggle()
        system.levels["usb"] = volumeOnly([0: 0.3])
        mic.devicesChanged()
        #expect(system.levels["usb"]?.volumes == [0: 0])
        mic.toggle()
        #expect(system.levels["usb"]?.volumes == [0: 0.7])
    }

    @Test func doesNotWriteWhenNothingChanged() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.toggle()
        let writes = system.writes
        mic.devicesChanged()
        #expect(system.writes == writes)
    }

    @Test func showsAndLiftsAMuteMadeElsewhere() {
        let system = FakeAudioInput([(device("built", isDefault: true), volumeOnly([0: 0]))])
        let mic = controller(system)
        #expect(mic.status == .mutedElsewhere)
        mic.toggle()
        #expect(mic.status == .live)
        #expect(system.levels["built"]?.volumes == [0: MicEngine.fallbackVolume])
    }

    @Test func pushToTalkOpensOnlyWhileHeld() {
        let system = FakeAudioInput([
            (device("built", isDefault: true), withMute()),
            (device("usb"), volumeOnly([0: 0.4]))
        ])
        let mic = controller(system)
        mic.toggle()
        mic.pushToTalk(held: true)
        #expect(mic.status == .talking)
        #expect(system.levels["built"]?.mute == false && system.levels["usb"]?.volumes == [0: 0.4])
        mic.devicesChanged()
        #expect(system.levels["built"]?.mute == false)
        mic.pushToTalk(held: false)
        #expect(mic.status == .muted)
        #expect(system.levels["built"]?.mute == true && system.levels["usb"]?.volumes == [0: 0])
    }

    @Test func pushToTalkDoesNothingWhileLive() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.pushToTalk(held: true)
        mic.pushToTalk(held: false)
        #expect(mic.status == .live)
        #expect(system.writes == 0)
    }

    @Test func toggleWhileTalkingLatchesTheMicOpen() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.toggle()
        mic.pushToTalk(held: true)
        mic.toggle()
        mic.pushToTalk(held: false)
        #expect(mic.status == .live)
        #expect(system.levels["built"]?.mute == false)
    }

    @Test func pushToTalkOverAnOutsideMuteKeepsItOnStop() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute(true))])
        let mic = controller(system)
        mic.pushToTalk(held: true)
        #expect(system.levels["built"]?.mute == false)
        mic.pushToTalk(held: false)
        #expect(system.levels["built"]?.mute == true)
        mic.stop()
        #expect(system.levels["built"]?.mute == true)
    }

    @Test func aTapMutesAndTheNextOneUnmutes() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.shortcut(pressed: true, at: 10)
        #expect(mic.status == .muted)
        mic.shortcut(pressed: false, at: 10.1)
        #expect(mic.status == .muted)
        mic.shortcut(pressed: true, at: 20)
        #expect(system.levels["built"]?.mute == false)
        mic.shortcut(pressed: false, at: 20.1)
        #expect(mic.status == .live)
    }

    @Test func holdingWhileMutedTalksUntilTheRelease() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.toggle()
        mic.shortcut(pressed: true, at: 10)
        #expect(mic.status == .talking)
        #expect(system.levels["built"]?.mute == false)
        mic.shortcut(pressed: false, at: 10 + MicController.holdTime)
        #expect(mic.status == .muted)
        #expect(system.levels["built"]?.mute == true)
    }

    @Test func holdingWhileLiveMutesAtOnceAndStaysMuted() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.shortcut(pressed: true, at: 10)
        #expect(system.levels["built"]?.mute == true)
        mic.shortcut(pressed: false, at: 15)
        #expect(mic.status == .muted)
    }

    @Test func aLostReleaseIsMadeUpForByTheNextHold() {
        let system = FakeAudioInput([(device("built", isDefault: true), withMute())])
        let mic = controller(system)
        mic.toggle()
        mic.shortcut(pressed: true, at: 10)
        mic.shortcut(pressed: true, at: 20)
        #expect(mic.status == .talking)
        mic.shortcut(pressed: false, at: 25)
        #expect(mic.status == .muted)
    }

    @Test func stopRestoresThePreviousState() {
        let system = FakeAudioInput([
            (device("built", isDefault: true), withMute()),
            (device("off"), withMute(true))
        ])
        let store = MemoryStore()
        let mic = controller(system, store)
        mic.toggle()
        mic.stop()
        #expect(system.levels["built"]?.mute == false)
        #expect(system.levels["off"]?.mute == true)
        #expect(store.saved == MicState())
    }

    @Test func restoresAnUnpluggedDeviceWhenItReturns() {
        let system = FakeAudioInput([
            (device("built", isDefault: true), withMute()),
            (device("usb"), volumeOnly([0: 0.4]))
        ])
        let mic = controller(system)
        mic.toggle()
        system.remove("usb")
        mic.devicesChanged()
        mic.toggle()
        system.add(device("usb"), volumeOnly([0: 0]))
        mic.devicesChanged()
        #expect(system.levels["usb"]?.volumes == [0: 0.4])
    }

    @Test func staysMutedAfterACrashAndStillKnowsTheOldVolume() {
        let system = FakeAudioInput([(device("usb", isDefault: true), volumeOnly([0: 0.7]))])
        let store = MemoryStore()
        controller(system, store).toggle()
        let restarted = controller(system, store)
        #expect(restarted.status == .muted)
        restarted.toggle()
        #expect(system.levels["usb"]?.volumes == [0: 0.7])
    }
}
