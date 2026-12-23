/// Toggle, push-to-talk and device changes, on top of `MicEngine`.
final class MicController {
    private let engine: MicEngine
    private let store: any MicStateStore
    private var state = MicState()
    private var talking = false

    init(system: any AudioInputSystem, store: any MicStateStore, report: @escaping (String) -> Void = { _ in }) {
        engine = MicEngine(system: system, report: report)
        self.store = store
    }

    var status: MicStatus {
        if talking { return .talking }
        guard state.muted else { return engine.isDefaultSilenced() ? .mutedElsewhere : .live }
        let live = engine.stillLive()
        return live.isEmpty ? .muted : .partlyMuted(live)
    }

    var unmutable: [String] {
        engine.unmutable()
    }

    /// A stored mute (Brol died while muted) is kept: a mic is never opened without being asked.
    func start() {
        state = store.load()
        devicesChanged()
    }

    /// Back to how the devices were before we touched them.
    func stop() {
        talking = false
        apply(engine.restore(state).with(muted: false))
    }

    func toggle() {
        if talking {
            // Latch: the mic stays open after the push-to-talk keys are released.
            talking = false
            apply(engine.release(state).with(muted: false))
        } else if state.muted {
            apply(engine.release(state).with(muted: false))
        } else if engine.isDefaultSilenced() {
            engine.openDefault()
            apply(state)
        } else {
            apply(engine.mute(state).with(muted: true))
        }
    }

    func pushToTalk(held: Bool) {
        if held {
            guard !talking, state.muted || engine.isDefaultSilenced() else { return }
            apply(state.muted ? state : engine.mute(state).with(muted: true))
            talking = true
            engine.open(state)
        } else if talking {
            talking = false
            apply(engine.mute(state))
        }
    }

    /// A device came or went, the default changed, or something else touched a mute or a volume.
    func devicesChanged() {
        guard !talking else { return }
        apply(state.muted ? engine.mute(state) : engine.release(state))
    }

    private func apply(_ next: MicState) {
        state = next
        store.save(next)
    }
}
