import Foundation

/// The USB-C ports: where they are, what is plugged in and the power it takes. macOS notes the power with the battery's
/// values, once a minute, so a new device has none at first, and a Mac without a battery never. What is plugged in is
/// known at once.
enum USBPorts {
    struct Place: Equatable, Sendable {
        let number: Int
        /// As macOS writes it: left-back.
        let name: String?
        var isConnected = true
    }

    static func read() -> [Details.Port] {
        let places = Registry.services("AppleHPMInterfaceType10") { entry -> Place? in
            guard let number = (Registry.property("PortNumber", of: entry) as? NSNumber)?.intValue else { return nil }
            let place = Registry.inherited("port-location", of: entry) as? Data
            return Place(number: number, name: place.map { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) },
                         isConnected: (Registry.property("ConnectionActive", of: entry) as? NSNumber)?.boolValue ?? true)
        }
        let devices = Registry.services("IOUSBHostDevice") { entry -> USBDevice? in
            guard let port = (Registry.inherited("UsbIOPort", of: entry) as? String).flatMap(USBDevice.port),
                  let location = Registry.property("locationID", of: entry) as? NSNumber,
                  let name = Registry.property("USB Product Name", of: entry) as? String else { return nil }
            return USBDevice(port: port, location: location.uint32Value, name: name)
        }
        let power = Registry.services("AppleSmartBattery") { Registry.property("PowerOutDetails", of: $0) as? [[String: Any]] }.first ?? []
        return Details.Port.all(places: places, devices: devices, power: power)
    }
}

struct USBDevice: Equatable, Sendable {
    let port: Int
    /// The bus, then the port at each hub on the way, four bits each.
    let location: UInt32
    let name: String

    /// The number at the end of the port's path: …/Port-USB-C@3.
    static func port(ofPath path: String) -> Int? { path.split(separator: "@").last.flatMap { Int($0) } }
}

extension Details.Port {
    static func all(places: [USBPorts.Place], devices: [USBDevice], power: [[String: Any]]) -> [Details.Port] {
        places.sorted { $0.number < $1.number }.map { place in
            let number = place.number
            // What is behind a hub has more digits: the hub itself is what is plugged in.
            let device = !place.isConnected ? nil : devices.filter { $0.port == number }.min { $0.location.trailingZeroBitCount > $1.location.trailingZeroBitCount }
            // Unplugged since macOS noted the power.
            let output = !place.isConnected ? nil : power.first { ($0["PortIndex"] as? NSNumber)?.intValue == number }
            return Details.Port(id: number, name: place.name.map { $0.split(separator: "-").map(\.capitalized).joined(separator: " ") } ?? "Port \(number)",
                                device: device?.name, watts: (output?["Watts"] as? NSNumber).map { $0.doubleValue / 1_000 },
                                // macOS's name for it: what the Mac gives as an adapter.
                                volts: (output?["AdapterVoltage"] as? NSNumber).flatMap { $0.doubleValue > 0 ? $0.doubleValue / 1_000 : nil })
        }
    }
}
