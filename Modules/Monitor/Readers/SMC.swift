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

    var fans: Double? {
        let count = Int(value("FNum") ?? 0)
        return Fans.level((0..<count).compactMap { fan in
            guard let speed = value("F\(fan)Ac"), let maximum = value("F\(fan)Mx") else { return nil }
            return (speed, maximum)
        })
    }

    var fanSpeeds: [Double] {
        (0..<Int(value("FNum") ?? 0)).compactMap { value("F\($0)Ac") }
    }

    var batteryCelsius: Double? { celsius { $0.hasPrefix("TB") && $0.hasSuffix("T") } }

    /// By part of the machine; the parts this Mac has no sensor for are left out.
    var temperatures: [Details.Temperature] {
        let parts: [(String, Double?)] = [
            ("Performance Cores", celsius { $0.hasPrefix("Tp") }), ("Efficiency Cores", celsius { $0.hasPrefix("Te") }),
            ("Hottest Core", cpuKeys.compactMap(value).max()), ("GPU", gpuCelsius), ("Hottest GPU Sensor", gpuKeys.compactMap(value).max()),
            ("SSD", celsius { $0.hasPrefix("TH0") }), ("Battery", batteryCelsius),
            ("Airflow Left", value("TaLP")), ("Airflow Right", value("TaRF")),
        ]
        return parts.compactMap { name, celsius in celsius.map { .init(id: name, celsius: $0) } }
    }

    private func celsius(_ isWanted: (String) -> Bool) -> Double? {
        Temperatures.mean(keys.filter(isWanted).compactMap(value))
    }

    // MARK: Keys

    private func value(_ key: String) -> Double? {
        guard let info = info(key) else { return nil }
        var message = Message()
        message.key = Self.code(key)
        message.info.size = info.size
        guard let answer = call(.readBytes, message) else { return nil }
        return withUnsafeBytes(of: answer.bytes) { bytes in
            switch Self.name(info.type) {
            case "flt ": Double(bytes.loadUnaligned(as: Float32.self))
            case "ui8 ": Double(bytes[0])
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
