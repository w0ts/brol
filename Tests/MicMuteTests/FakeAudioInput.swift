@testable import MicMute

/// In-memory input devices. Only the fake is mutable: it stands for the hardware.
final class FakeAudioInput: AudioInputSystem {
    struct WriteRefused: Error {}

    var list: [InputDevice]
    var levels: [String: DeviceLevel]
    /// Devices whose mute property reports success but changes nothing.
    var muteIgnored: Set<String> = []
    private(set) var writes = 0

    init(_ devices: [(InputDevice, DeviceLevel)]) {
        list = devices.map(\.0)
        levels = Dictionary(uniqueKeysWithValues: devices.map { ($0.0.uid, $0.1) })
    }

    func devices() throws -> [InputDevice] { list }

    func level(of uid: String) throws -> DeviceLevel {
        guard let level = levels[uid] else { throw WriteRefused() }
        return level
    }

    func setMute(_ mute: Bool, of uid: String) throws {
        let level = try level(of: uid)
        guard level.mute != nil else { throw WriteRefused() }
        writes += 1
        if muteIgnored.contains(uid) { return }
        levels[uid] = DeviceLevel(mute: mute, volumes: level.volumes)
    }

    func setVolumes(_ volumes: [UInt32: Float], of uid: String) throws {
        let level = try level(of: uid)
        writes += 1
        levels[uid] = DeviceLevel(mute: level.mute, volumes: level.volumes.merging(volumes) { $1 })
    }

    func add(_ device: InputDevice, _ level: DeviceLevel) {
        list += [device]
        levels[device.uid] = level
    }

    func remove(_ uid: String) {
        list = list.filter { $0.uid != uid }
    }

    func makeDefault(_ uid: String) {
        list = list.map {
            InputDevice(uid: $0.uid, name: $0.name, isDefault: $0.uid == uid, isVirtual: $0.isVirtual,
                        isRunning: $0.isRunning)
        }
    }

    func setRunning(_ uid: String, _ running: Bool = true) {
        list = list.map {
            InputDevice(uid: $0.uid, name: $0.name, isDefault: $0.isDefault, isVirtual: $0.isVirtual,
                        isRunning: $0.uid == uid ? running : $0.isRunning)
        }
    }
}

func device(_ uid: String, isDefault: Bool = false, isVirtual: Bool = false) -> InputDevice {
    InputDevice(uid: uid, name: uid.uppercased(), isDefault: isDefault, isVirtual: isVirtual, isRunning: false)
}

func withMute(_ mute: Bool = false, volume: Float = 0.6) -> DeviceLevel {
    DeviceLevel(mute: mute, volumes: [0: volume])
}

func volumeOnly(_ volumes: [UInt32: Float]) -> DeviceLevel {
    DeviceLevel(mute: nil, volumes: volumes)
}
