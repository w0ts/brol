import CoreAudio

/// The Mac's input devices. Device ids are looked up by UID on every call, as they change on replug.
struct CoreAudioInputSystem: AudioInputSystem {
    struct UnknownDevice: Error {
        let uid: String
    }

    private let scope = kAudioObjectPropertyScopeInput

    func devices() throws -> [InputDevice] {
        let defaultID = try CoreAudioProperty(CoreAudioProperty.system, kAudioHardwarePropertyDefaultInputDevice)
            .value(AudioObjectID(kAudioObjectUnknown))
        return try inputIDs().compactMap { id in
            // A device can vanish between the list and these reads; the next notification covers it.
            guard let uid = try? CoreAudioProperty(id, kAudioDevicePropertyDeviceUID).string() else { return nil }
            let name = (try? CoreAudioProperty(id, kAudioObjectPropertyName).string()) ?? uid
            let transport = (try? CoreAudioProperty(id, kAudioDevicePropertyTransportType).value(UInt32(0))) ?? 0
            let virtual = [kAudioDeviceTransportTypeVirtual, kAudioDeviceTransportTypeAggregate].contains(transport)
            let running = (try? runningProperty(id).value(UInt32(0))) == 1
            return InputDevice(uid: uid, name: name, isDefault: id == defaultID, isVirtual: virtual, isRunning: running)
        }
    }

    func level(of uid: String) throws -> DeviceLevel {
        let id = try id(of: uid)
        let mute = muteProperty(id)
        let volumes = try volumeElements(id).map { element in
            (element, try volumeProperty(id, element).value(Float32(0)))
        }
        return DeviceLevel(
            mute: mute.isSettable ? try mute.value(UInt32(0)) != 0 : nil,
            volumes: Dictionary(uniqueKeysWithValues: volumes)
        )
    }

    func setMute(_ mute: Bool, of uid: String) throws {
        try muteProperty(id(of: uid)).set(UInt32(mute ? 1 : 0))
    }

    func setVolumes(_ volumes: [UInt32: Float], of uid: String) throws {
        let id = try id(of: uid)
        for (element, volume) in volumes {
            try volumeProperty(id, element).set(Float32(volume))
        }
    }

    /// Ids of the devices that can record.
    func inputIDs() throws -> [AudioObjectID] {
        try CoreAudioProperty(CoreAudioProperty.system, kAudioHardwarePropertyDevices).objects().filter { id in
            let streams = CoreAudioProperty(id, kAudioDevicePropertyStreamConfiguration, scope: scope)
            return ((try? streams.channelCount()) ?? 0) > 0
        }
    }

    func runningProperty(_ id: AudioObjectID) -> CoreAudioProperty {
        CoreAudioProperty(id, kAudioDevicePropertyDeviceIsRunningSomewhere)
    }

    func muteProperty(_ id: AudioObjectID) -> CoreAudioProperty {
        CoreAudioProperty(id, kAudioDevicePropertyMute, scope: scope)
    }

    func volumeProperty(_ id: AudioObjectID, _ element: AudioObjectPropertyElement) -> CoreAudioProperty {
        CoreAudioProperty(id, kAudioDevicePropertyVolumeScalar, scope: scope, element: element)
    }

    /// The main volume if it can be set, else the per-channel ones.
    func volumeElements(_ id: AudioObjectID) throws -> [AudioObjectPropertyElement] {
        if volumeProperty(id, kAudioObjectPropertyElementMain).isSettable { return [kAudioObjectPropertyElementMain] }
        let streams = CoreAudioProperty(id, kAudioDevicePropertyStreamConfiguration, scope: scope)
        let channels = try streams.channelCount()
        guard channels > 0 else { return [] }
        return (1...AudioObjectPropertyElement(channels)).filter { volumeProperty(id, $0).isSettable }
    }

    private func id(of uid: String) throws -> AudioObjectID {
        let match = try inputIDs().first { id in
            (try? CoreAudioProperty(id, kAudioDevicePropertyDeviceUID).string()) == uid
        }
        guard let match else { throw UnknownDevice(uid: uid) }
        return match
    }
}
