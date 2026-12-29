import Foundation
import IOKit

/// Reads the fans and temperature sensors from the System Management Controller. It never writes.
/// The call's memory layout is from Stats (Monitor-NOTICE.txt).
final class SMC {
    private enum Command: UInt8 {
        case readBytes = 5
        case keyAtIndex = 8
        case keyInfo = 9
    }

    private struct Message {
        var key: UInt32 = 0
        var version: (UInt8, UInt8, UInt8, UInt8, UInt16) = (0, 0, 0, 0, 0)
        var limits: (UInt16, UInt16, UInt32, UInt32, UInt32) = (0, 0, 0, 0, 0)
        var info = Info()
        var padding: UInt16 = 0
        var result: UInt8 = 0
        var status: UInt8 = 0
        var command: UInt8 = 0
        var index: UInt32 = 0
        var bytes: (UInt64, UInt64, UInt64, UInt64) = (0, 0, 0, 0)
    }

    private struct Info {
        var size: UInt32 = 0
        var type: UInt32 = 0
        var attributes: UInt8 = 0
    }

    /// The controller only takes messages of 80 bytes.
    static let messageSize = MemoryLayout<Message>.stride
    private static let selector: UInt32 = 2
    private let connection: io_connect_t
    private var infos: [String: Info] = [:]
    private lazy var keys = allKeys()
    private lazy var cpuKeys = keys.filter { $0.hasPrefix("Tp") || $0.hasPrefix("Te") }
    private lazy var gpuKeys = keys.filter { $0.hasPrefix("Tg") }

    init?() {
        let service = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("AppleSMC"))
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }
        var connection: io_connect_t = 0
        guard IOServiceOpen(service, mach_task_self_, 0, &connection) == kIOReturnSuccess else { return nil }
        self.connection = connection
    }

    deinit { IOServiceClose(connection) }

    var cpuCelsius: Double? { Temperatures.mean(cpuKeys.compactMap(value)) }
    var gpuCelsius: Double? { Temperatures.mean(gpuKeys.compactMap(value)) }

    var fans: [Details.Fan] {
        let count = Int(value("FNum") ?? 0)
        return (0..<count).compactMap { fan in
            guard let speed = value("F\(fan)Ac") else { return nil }
            let level = value("F\(fan)Mx").flatMap { Fans.level(speed: speed, idle: value("F\(fan)Mn") ?? 0, maximum: $0) }
            let name = count == 2 ? ["Left Fan", "Right Fan"][fan] : "Fan \(fan + 1)"
            return .init(id: name, speed: speed, level: level)
        }
    }

    /// Into the battery when positive. New every second; the battery's values in the registry are up to a minute old.
    var batteryWatts: Double? {
        guard let milliamperes = value("B0AC"), let millivolts = value("B0AV"), millivolts > 0 else { return nil }
        return milliamperes * millivolts / 1_000_000
    }

    var batteryVolts: Double? { value("B0AV").flatMap { $0 > 0 ? $0 / 1_000 : nil } }
    var railVolts: Double? { value("VP0R") }

    /// Measured where the power comes in, so a little less than the adapter was asked for. nil without one.
    /// Times the current (ID0R) it is the adapter's power (PDTR), measured with a 20 W adapter.
    var adapterVolts: Double? { Adapter.volts(value("VD0R")) }

    var batteryCelsius: Double? { Temperatures.mean(keys(from: "TB").compactMap(value)) }

    func keys(from prefix: String) -> [String] { keys.filter { $0.hasPrefix(prefix) }.sorted() }

    // MARK: Keys

    func value(_ key: String) -> Double? {
        guard let info = info(key) else { return nil }
        var message = Message()
        message.key = Self.code(key)
        message.info.size = info.size
        guard let answer = call(.readBytes, message) else { return nil }
        return withUnsafeBytes(of: answer.bytes) { bytes in
            switch Self.name(info.type) {
            case "flt ": Double(bytes.loadUnaligned(as: Float32.self))
            case "ui8 ": Double(bytes[0])
            case "si16": Double(bytes.loadUnaligned(as: Int16.self))
            case "ui16": Double(bytes.loadUnaligned(as: UInt16.self))
            case "ui32": Double(UInt32(bigEndian: bytes.loadUnaligned(as: UInt32.self)))
            default: nil
            }
        }
    }

    private func info(_ key: String) -> Info? {
        if let known = infos[key] { return known }
        var message = Message()
        message.key = Self.code(key)
        guard let info = call(.keyInfo, message)?.info else { return nil }
        infos[key] = info
        return info
    }

    private func allKeys() -> [String] {
        (0..<UInt32(value("#KEY") ?? 0)).compactMap { index in
            var message = Message()
            message.index = index
            return call(.keyAtIndex, message).map { Self.name($0.key) }
        }
    }

    private func call(_ command: Command, _ message: Message) -> Message? {
        var input = message
        input.command = command.rawValue
        var output = Message()
        var size = MemoryLayout<Message>.stride
        let status = IOConnectCallStructMethod(connection, Self.selector, &input, size, &output, &size)
        return status == kIOReturnSuccess && output.result == 0 ? output : nil
    }

    private static func code(_ key: String) -> UInt32 { key.utf8.reduce(0) { $0 << 8 | UInt32($1) } }

    private static func name(_ code: UInt32) -> String {
        String(decoding: [24, 16, 8, 0].map { UInt8(truncatingIfNeeded: code >> UInt32($0)) }, as: UTF8.self)
    }
}
