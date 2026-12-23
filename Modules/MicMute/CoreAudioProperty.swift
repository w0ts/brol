import CoreAudio
import Foundation

struct CoreAudioError: LocalizedError {
    let selector: AudioObjectPropertySelector
    let status: OSStatus

    var errorDescription: String? { "CoreAudio property \(selector) failed with status \(status)" }
}

/// Typed access to one property of an audio object.
struct CoreAudioProperty {
    static let system = AudioObjectID(kAudioObjectSystemObject)

    let object: AudioObjectID
    let address: AudioObjectPropertyAddress

    init(
        _ object: AudioObjectID,
        _ selector: AudioObjectPropertySelector,
        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal,
        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain
    ) {
        self.object = object
        address = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    var exists: Bool {
        var address = address
        return AudioObjectHasProperty(object, &address)
    }

    var isSettable: Bool {
        var address = address
        var settable: DarwinBoolean = false
        return exists && AudioObjectIsPropertySettable(object, &address, &settable) == noErr && settable.boolValue
    }

    func value<T: BitwiseCopyable>(_ initial: T) throws -> T {
        var address = address
        var value = initial
        var size = UInt32(MemoryLayout<T>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value))
        return value
    }

    func set<T: BitwiseCopyable>(_ value: T) throws {
        var address = address
        var value = value
        try check(AudioObjectSetPropertyData(object, &address, 0, nil, UInt32(MemoryLayout<T>.size), &value))
    }

    func string() throws -> String {
        var address = address
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value))
        guard let value else {
            throw CoreAudioError(selector: address.mSelector, status: kAudioHardwareUnspecifiedError)
        }
        return value.takeRetainedValue() as String
    }

    func objects() throws -> [AudioObjectID] {
        var address = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size))
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard !ids.isEmpty else { return [] }
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, &ids))
        return Array(ids.prefix(Int(size) / MemoryLayout<AudioObjectID>.size))
    }

    /// The channel count of a stream configuration property.
    func channelCount() throws -> Int {
        var address = address
        var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size))
        guard size > 0 else { return 0 }
        let alignment = MemoryLayout<AudioBufferList>.alignment
        let raw = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: alignment)
        defer { raw.deallocate() }
        try check(AudioObjectGetPropertyData(object, &address, 0, nil, &size, raw))
        let list = UnsafeMutableAudioBufferListPointer(raw.assumingMemoryBound(to: AudioBufferList.self))
        return list.reduce(0) { $0 + Int($1.mNumberChannels) }
    }

    private func check(_ status: OSStatus) throws {
        guard status == noErr else { throw CoreAudioError(selector: address.mSelector, status: status) }
    }
}
