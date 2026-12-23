@testable import Logitech

/// A link whose replies come from a closure; everything written is kept.
@MainActor
final class FakeLink: HIDPPLink {
    var onReport: (@MainActor ([UInt8]) -> Void)?
    var written: [[UInt8]] = []
    var answer: ([UInt8]) -> [[UInt8]] = { _ in [] }

    func write(_ bytes: [UInt8]) throws {
        written.append(bytes)
        answer(bytes).forEach(receive)
    }

    func receive(_ bytes: [UInt8]) {
        onReport?(bytes)
    }
}

func short(_ bytes: UInt8...) -> [UInt8] {
    [0x10] + bytes + [UInt8](repeating: 0, count: 6 - bytes.count)
}

func long(_ bytes: [UInt8]) -> [UInt8] {
    [0x11] + bytes + [UInt8](repeating: 0, count: 19 - bytes.count)
}

/// A Unifying (or Bolt) receiver with devices behind it, answering with the bytes the real MX Keys and MX Master 3 gave.
@MainActor
final class FakeReceiver {
    struct Device {
        var name: String
        var type: UInt8
        var online = true
        var battery: UInt8 = 100
        var charging = false
        /// SmartShift mode and speed; nil: no wheel.
        var wheel: [UInt8]?
        /// getBacklightConfig's first bytes; nil: no backlight.
        var backlight: [UInt8]?
    }

    private static let featureIndexes: [UInt16: UInt8] = [0x1000: 7, 0x1982: 0x0b, 0x1d4b: 4, 0x2110: 0x0d]

    let link = FakeLink()
    /// Bolt keeps its pairing table elsewhere and pairs through other registers.
    var isBolt = false
    /// Sent right after discovery starts, and after a device is picked.
    var afterDiscovery: [[UInt8]] = []
    var afterPick: [[UInt8]] = []
    var pickError: UInt8?
    /// What comes back for the second part of a long name; nil: the name.
    var secondNamePart: [[UInt8]]?
    var devices: [UInt8: Device]
    var flags: [UInt8] = [0x00, 0x01, 0x00]
    /// Sent right after the lock is opened.
    var afterLockOpen: [[UInt8]] = []
    var lockOpenError: UInt8?
    /// The wheel takes the write but its reply is lost.
    var losesWheelReplies = false

    static let keys = Device(name: "MX Keys", type: 1, backlight: [0x01, 0x05, 0x05])
    static let mouse = Device(name: "MX Master 3", type: 2, wheel: [2, 10, 10])

    init(devices: [UInt8: Device] = [1: FakeReceiver.keys, 2: FakeReceiver.mouse]) {
        self.devices = devices
        link.answer = { [weak self] in self?.reply(to: $0) ?? [] }
    }

    /// Register writes and feature calls that change something.
    var writes: [[UInt8]] {
        link.written.filter { bytes in
            if bytes[0] == 0x10 { return bytes[2] == 0x80 }
            if bytes[1] == 0xff { return bytes[2] == 0x82 }
            let function = bytes[3] >> 4
            return (bytes[2] == 0x0d && function == 1) || (bytes[2] == 0x0b && function == 1)
        }
    }

    private func reply(to bytes: [UInt8]) -> [[UInt8]] {
        bytes[1] == 0xff ? receiverReply(bytes) : deviceReply(bytes)
    }

    private func receiverReply(_ bytes: [UInt8]) -> [[UInt8]] {
        let subID = bytes[2], register = bytes[3]
        switch (subID, register) {
        case (0x81, 0x00):
            return [short(0xff, 0x81, 0x00, flags[0], flags[1], flags[2])]
        case (0x80, 0x00):
            flags = Array(bytes[4...6])
            return [short(0xff, 0x80, 0x00)]
        case (0x80, 0xb2):
            if bytes[4] == 0x01, let code = lockOpenError { return [short(0xff, 0x8f, 0x80, 0xb2, code)] }
            if bytes[4] == 0x03 { devices[bytes[5]] = nil }
            return [short(0xff, 0x80, 0xb2)] + (bytes[4] == 0x01 ? afterLockOpen : [])
        case (0x80, 0xc0):
            return [short(0xff, 0x80, 0xc0)] + (bytes[5] == 0x01 ? afterDiscovery : [])
        case (0x82, 0xc1):
            if bytes[4] == 0x01, let code = pickError { return [short(0xff, 0x8f, 0x82, 0xc1, code)] }
            if bytes[4] == 0x03 { devices[bytes[5]] = nil }
            return [short(0xff, 0x82, 0xc1)] + (bytes[4] == 0x01 ? afterPick : [])
        case (0x83, 0xb5):
            if isBolt, bytes[4] & 0xf0 == 0x60, bytes[5] == 2, let secondNamePart { return secondNamePart }
            return [isBolt ? boltInfo(bytes[4], bytes[5]) : info(bytes[4])]
        default:
            return []
        }
    }

    private func info(_ sub: UInt8) -> [UInt8] {
        let slot = (sub & 0x0f) + 1
        if sub == 0x03 { return long([0xff, 0x83, 0xb5, 0x03, 0xb1, 0xe9, 0x98, 0xe9, 0x0a, 0x06]) }
        guard let device = devices[slot] else { return short(0xff, 0x8f, 0x83, 0xb5, 0x03) }
        if sub & 0xf0 == 0x20 {
            return long([0xff, 0x83, 0xb5, sub, 0x0c, 0x14, 0x40, 0x8a, 0x04, 0x02, device.type])
        }
        return long([0xff, 0x83, 0xb5, sub, UInt8(device.name.utf8.count)] + Array(device.name.utf8))
    }

    private func boltInfo(_ sub: UInt8, _ part: UInt8) -> [UInt8] {
        guard let device = devices[sub & 0x0f] else { return short(0xff, 0x8f, 0x83, 0xb5, 0x03) }
        if sub & 0xf0 == 0x50 { return long([0xff, 0x83, 0xb5, sub, 0x20 | device.type, 0x34, 0xb0]) }
        let name = Array(device.name.utf8)
        return long([0xff, 0x83, 0xb5, sub, part]
            + (part == 1 ? [UInt8(name.count)] + name.prefix(13) : Array(name.dropFirst(13).prefix(14))))
    }

    private func deviceReply(_ bytes: [UInt8]) -> [[UInt8]] {
        let slot = bytes[1], index = bytes[2], address = bytes[3], function = bytes[3] >> 4
        guard let device = devices[slot], device.online else {
            return [short(slot, 0x8f, index, address, 0x09)]
        }
        let head = [slot, index, address]
        switch (index, function) {
        case (0, 1):
            return [long(head + [4, 5, bytes[6]])]
        case (0, 0):
            let id = UInt16(bytes[4]) << 8 | UInt16(bytes[5])
            let present = switch id {
            case 0x2110: device.wheel != nil
            case 0x1982: device.backlight != nil
            default: Self.featureIndexes[id] != nil
            }
            return [long(head + [present ? Self.featureIndexes[id] ?? 0 : 0, 0, 1])]
        case (7, 0):
            return [long(head + [device.battery, 50, device.charging ? 1 : 0])]
        case (0x0d, 0):
            return [long(head + (device.wheel ?? []))]
        case (0x0d, 1):
            devices[slot]?.wheel = [bytes[4], bytes[5], 10]
            if losesWheelReplies { return [] }
            return [long(head + [bytes[4], bytes[5], 10])]
        case (0x0b, 0):
            return [long(head + (device.backlight ?? []))]
        case (0x0b, 1):
            devices[slot]?.backlight = [bytes[4], bytes[5], 0x05]
            return [long(head)]
        case (0x0b, 2):
            return [long(head + [8, 2, 2])]
        default:
            return []
        }
    }
}
