/// Reads what is on a link: a receiver's slots, or one direct device. Writes only the ratchet setting.
@MainActor
final class DeviceReader {
    /// `0x1d4b` wireless device status.
    private static let reconnectFeature: UInt16 = 0x1d4b

    /// A wheel as last found: where it is and how to talk to it.
    private struct Wheel {
        let name: String
        let place: LogiDevice.Place
        let smartShift: SmartShift
    }

    /// The setting found before the first ratchet write, by device name: a mouse keeps its name across slots,
    /// replugs and Bluetooth, and another device never gets its setting.
    private var originals: [String: WheelState] = [:]
    /// By device id (place): only what is there now.
    private var wheels: [String: Wheel] = [:]

    /// Every device paired to the receiver, asleep ones included.
    func receiverDevices(on channel: HIDPPChannel, link: String, keepRatchet: Bool) async throws -> [LogiDevice] {
        let paired = try await UnifyingReceiver(channel: channel).pairedDevices()
        forgetWheels(on: link, unlessIn: paired)
        var devices: [LogiDevice] = []
        for slot in paired {
            let entry = LogiDevice(
                place: .receiver(link: link, slot: slot.slot),
                name: slot.name, kind: slot.kind, isOnline: false
            )
            devices.append(await details(of: entry, on: channel, keepRatchet: keepRatchet))
        }
        return devices
    }

    /// nil when the link is not a HID++ 2.0 device that answers.
    func directDevice(on channel: HIDPPChannel, link: String, keepRatchet: Bool) async throws -> LogiDevice? {
        let device = HIDPPDevice(channel: channel, index: HIDPPDevice.directIndex)
        guard try await device.ping(), let identity = try await DeviceName.read(from: device) else { return nil }
        let entry = LogiDevice(place: .direct(link: link), name: identity.name, kind: identity.kind, isOnline: false)
        return await details(of: entry, on: channel, keepRatchet: keepRatchet)
    }

    /// The entry with what an awake device tells; unchanged (offline) when it does not answer.
    private func details(of entry: LogiDevice, on channel: HIDPPChannel, keepRatchet: Bool) async -> LogiDevice {
        let device = HIDPPDevice(channel: channel, index: entry.place.index)
        var result = entry
        do {
            guard try await device.ping() else { return entry }
            result.isOnline = true
            result.battery = try await BatteryReading.read(from: device)
            result.backlight = try await BacklightState.read(from: device)
            result.reconnectIndex = try await device.feature(Self.reconnectFeature)?.index
            result.wheel = try await applyRatchet(to: device, entry: entry, keep: keepRatchet)
        } catch {
            logitechLog("\(entry.name): \(error)")
        }
        return result
    }

    /// The wheel as it is afterwards; nil for a device without SmartShift.
    private func applyRatchet(to device: HIDPPDevice, entry: LogiDevice, keep: Bool) async throws -> WheelState? {
        guard let smartShift = try await SmartShift.find(on: device) else {
            wheels[entry.id] = nil
            return nil
        }
        let current = try await smartShift.read(from: device)
        let step = RatchetStep.deciding(current: current, keep: keep, original: originals[entry.name])
        wheels[entry.id] = Wheel(name: entry.name, place: entry.place, smartShift: smartShift)
        // Remembered before the write: the module may stop, or the reply get lost, while it is under way.
        if let original = step.original { originals[entry.name] = original }
        if let wanted = step.write { try await smartShift.write(wanted, to: device) }
        originals[entry.name] = step.original
        return step.write ?? current
    }

    /// Slots that were emptied or given to another device since they were read.
    private func forgetWheels(on link: String, unlessIn paired: [UnifyingReceiver.PairedSlot]) {
        wheels = wheels.filter { _, wheel in
            wheel.place.link != link
                || paired.contains { $0.slot == wheel.place.index && $0.name == wheel.name }
        }
    }

    /// The device left the receiver: its slot may hold another one next.
    func forget(_ id: String) {
        wheels[id] = nil
    }

    /// The reports that give each wheel its setting back, to send without waiting on any reply.
    func restoreRequests(on channels: [String: HIDPPChannel]) -> [(channel: HIDPPChannel, report: HIDPPReport)] {
        wheels.values.compactMap { wheel in
            guard let channel = channels[wheel.place.link], let original = originals[wheel.name] else { return nil }
            let device = HIDPPDevice(channel: channel, index: wheel.place.index)
            return (channel, wheel.smartShift.writeRequest(original, to: device))
        }
    }
}
