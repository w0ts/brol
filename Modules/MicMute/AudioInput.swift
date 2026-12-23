/// An input device as the mute logic sees it. The UID survives unplugging, the CoreAudio id does not.
struct InputDevice: Equatable, Sendable {
    let uid: String
    let name: String
    let isDefault: Bool
    /// Loopback and aggregate devices: muting them breaks audio routing and their real mics are muted anyway.
    let isVirtual: Bool
    /// Something is recording from it right now.
    let isRunning: Bool
}

/// The input controls of one device. Only controls that can be written are listed.
struct DeviceLevel: Codable, Equatable, Sendable {
    /// nil when the device has no settable mute property.
    let mute: Bool?
    /// Volume per CoreAudio element (0 is the main one); empty when the volume cannot be set.
    let volumes: [UInt32: Float]

    /// Some devices (an iPhone used as a microphone) offer neither a mute nor a volume.
    var isControllable: Bool {
        mute != nil || !volumes.isEmpty
    }

    var isSilenced: Bool {
        mute == true || isVolumeZero
    }

    var isVolumeZero: Bool {
        !volumes.isEmpty && volumes.values.allSatisfy { $0 <= 0.001 }
    }
}

protocol AudioInputSystem {
    func devices() throws -> [InputDevice]
    func level(of uid: String) throws -> DeviceLevel
    func setMute(_ mute: Bool, of uid: String) throws
    func setVolumes(_ volumes: [UInt32: Float], of uid: String) throws
}
