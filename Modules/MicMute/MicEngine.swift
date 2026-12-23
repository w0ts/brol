/// The device operations. Takes a state and returns the next one; every write is skipped when not needed, so
/// running an operation again (on each CoreAudio notification) causes no further notifications.
struct MicEngine {
    /// Given to a device that was at volume 0 before and now has to be heard.
    static let fallbackVolume: Float = 0.75

    let system: any AudioInputSystem
    let report: (String) -> Void

    /// Silences every real input device and the default one.
    func mute(_ state: MicState) -> MicState {
        let saved = targets().reduce(state.saved) { saved, device in
            guard let level = level(device.uid) else { return saved }
            if level.isSilenced {
                // Remember an outside mute of the default input, so that push-to-talk can open it and stop() keeps it.
                guard device.isDefault, saved[device.uid] == nil else { return saved }
                return saved.merging([device.uid: changedControl(of: level)]) { old, _ in old }
            }
            guard let previous = silence(device.uid, level) else { return saved }
            return saved.merging([device.uid: previous]) { old, _ in old }
        }
        return state.with(saved: saved)
    }

    /// Makes every device we muted audible again, keeping the saved values (push-to-talk).
    func open(_ state: MicState) {
        for device in present() {
            guard let previous = state.saved[device.uid] else { continue }
            write(audible(previous), to: device.uid)
        }
    }

    /// `open`, then forgets what was done. Devices that are unplugged stay saved until they come back.
    func release(_ state: MicState) -> MicState {
        open(state)
        return forgetPresent(state)
    }

    /// Puts every device back exactly as it was.
    func restore(_ state: MicState) -> MicState {
        for device in present() {
            guard let previous = state.saved[device.uid] else { continue }
            write(previous, to: device.uid)
        }
        return forgetPresent(state)
    }

    /// Lifts a mute that was not ours from the default input.
    func openDefault() {
        guard let device = present().first(where: \.isDefault), let level = level(device.uid) else { return }
        write(audible(level), to: device.uid)
    }

    func isDefaultSilenced() -> Bool {
        guard let device = present().first(where: \.isDefault), let level = level(device.uid) else { return false }
        return level.isSilenced
    }

    /// Names of the devices that should be silent and are not. A device without controls only counts while it can
    /// be heard: as the default input, or when something is recording from it.
    func stillLive() -> [String] {
        targets().filter { device in
            guard let level = level(device.uid) else { return true }
            return !level.isSilenced && (level.isControllable || device.isDefault || device.isRunning)
        }.map(\.name)
    }

    /// Names of the devices that offer nothing to mute them with.
    func unmutable() -> [String] {
        targets().filter { level($0.uid)?.isControllable == false }.map(\.name)
    }

    // MARK: - One device

    /// Mutes by the mute property, else by volume 0. Returns the previous value of what was changed.
    private func silence(_ uid: String, _ level: DeviceLevel) -> DeviceLevel? {
        if let mute = level.mute {
            write(DeviceLevel(mute: true, volumes: [:]), to: uid)
            if self.level(uid)?.mute == true { return DeviceLevel(mute: mute, volumes: [:]) }
        }
        guard !level.volumes.isEmpty else { return nil }
        write(DeviceLevel(mute: nil, volumes: level.volumes.mapValues { _ in 0 }), to: uid)
        return DeviceLevel(mute: nil, volumes: level.volumes)
    }

    private func changedControl(of level: DeviceLevel) -> DeviceLevel {
        level.mute == true
            ? DeviceLevel(mute: true, volumes: [:])
            : DeviceLevel(mute: nil, volumes: level.volumes)
    }

    /// The same controls, set so that the device is heard.
    private func audible(_ level: DeviceLevel) -> DeviceLevel {
        DeviceLevel(
            mute: level.mute.map { _ in false },
            volumes: level.isVolumeZero ? level.volumes.mapValues { _ in Self.fallbackVolume } : level.volumes
        )
    }

    private func write(_ wanted: DeviceLevel, to uid: String) {
        guard let current = level(uid) else { return }
        do {
            if let mute = wanted.mute, current.mute != mute { try system.setMute(mute, of: uid) }
            let changed = wanted.volumes.filter { current.volumes[$0.key] != $0.value }
            if !changed.isEmpty { try system.setVolumes(changed, of: uid) }
        } catch {
            report("cannot write \(uid): \(error)")
        }
    }

    // MARK: - Devices

    private func forgetPresent(_ state: MicState) -> MicState {
        let uids = Set(present().map(\.uid))
        return state.with(saved: state.saved.filter { !uids.contains($0.key) })
    }

    private func targets() -> [InputDevice] {
        present().filter { !$0.isVirtual || $0.isDefault }
    }

    private func present() -> [InputDevice] {
        do {
            return try system.devices()
        } catch {
            report("cannot list input devices: \(error)")
            return []
        }
    }

    private func level(_ uid: String) -> DeviceLevel? {
        do {
            return try system.level(of: uid)
        } catch {
            report("cannot read \(uid): \(error)")
            return nil
        }
    }
}
