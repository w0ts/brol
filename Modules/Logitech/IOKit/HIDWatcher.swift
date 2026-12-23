import Foundation
import IOKit.hid

/// Reports Logitech HID++ interfaces as they appear and go: the ones present at `start` too.
@MainActor
final class HIDWatcher {
    struct Found {
        let id: String
        let productID: Int
        let device: IOHIDDevice
    }

    static let vendorID = 0x046d
    /// HID++ collections: USB, receivers and Bluetooth classic on 0xff00; Bluetooth LE on 0xff43.
    private static let usagePages = [0xff00, 0xff43]

    private let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    private let onAdd: @MainActor (Found) -> Void
    private let onRemove: @MainActor (String) -> Void

    init(onAdd: @escaping @MainActor (Found) -> Void, onRemove: @escaping @MainActor (String) -> Void) {
        self.onAdd = onAdd
        self.onRemove = onRemove
    }

    func start() {
        let matching = Self.usagePages.map { page in
            [kIOHIDVendorIDKey: Self.vendorID, kIOHIDDeviceUsagePageKey: page] as CFDictionary
        }
        IOHIDManagerSetDeviceMatchingMultiple(manager, matching as CFArray)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDManagerRegisterDeviceMatchingCallback(manager, { context, _, _, device in
            guard let context else { return }
            let watcher = Unmanaged<HIDWatcher>.fromOpaque(context).takeUnretainedValue()
            let found = Found(
                id: HIDWatcher.identifier(of: device),
                productID: IOHIDDeviceGetProperty(device, kIOHIDProductIDKey as CFString) as? Int ?? 0,
                device: device
            )
            // Scheduled on the main run loop below.
            MainActor.assumeIsolated { watcher.onAdd(found) }
        }, context)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, { context, _, _, device in
            guard let context else { return }
            let watcher = Unmanaged<HIDWatcher>.fromOpaque(context).takeUnretainedValue()
            let id = HIDWatcher.identifier(of: device)
            MainActor.assumeIsolated { watcher.onRemove(id) }
        }, context)
        IOHIDManagerScheduleWithRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    func stop() {
        IOHIDManagerRegisterDeviceMatchingCallback(manager, nil, nil)
        IOHIDManagerRegisterDeviceRemovalCallback(manager, nil, nil)
        IOHIDManagerUnscheduleFromRunLoop(manager, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
    }

    /// The registry entry, which stays the same for as long as the device is there.
    nonisolated private static func identifier(of device: IOHIDDevice) -> String {
        var entry: UInt64 = 0
        IORegistryEntryGetRegistryEntryID(IOHIDDeviceGetService(device), &entry)
        return "hid:\(entry)"
    }
}
