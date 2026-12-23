import Foundation
import IOKit.hid

/// A HID++ endpoint on an IOHIDDevice. Opened without seizing it, so other readers keep working.
/// Only HID++ reports are looked at; a Bluetooth keyboard's other reports are dropped unread.
@MainActor
final class IOHIDLink: HIDPPLink {
    struct OpenError: LocalizedError {
        let code: IOReturn
        /// Input Monitoring is what a keyboard or mouse collection needs.
        var isDenied: Bool { code == kIOReturnNotPermitted }
        var errorDescription: String? {
            isDenied ? "Input Monitoring is not allowed" : "could not open the device (\(String(format: "0x%08x", code)))"
        }
    }

    var onReport: (@MainActor ([UInt8]) -> Void)?

    private static let bufferSize = 64
    private let device: IOHIDDevice
    private let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
    private var isOpen = false

    init(device: IOHIDDevice) throws {
        self.device = device
        buffer.initialize(repeating: 0, count: Self.bufferSize)
        let code = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        guard code == kIOReturnSuccess else {
            buffer.deallocate()
            throw OpenError(code: code)
        }
        isOpen = true
        IOHIDDeviceScheduleWithRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceRegisterInputReportCallback(
            device, buffer, Self.bufferSize,
            { context, _, _, _, reportID, report, length in
                guard let context, length > 0,
                      reportID == UInt32(HIDPPReport.shortID) || reportID == UInt32(HIDPPReport.longID)
                else { return }
                let bytes = Array(UnsafeBufferPointer(start: report, count: length))
                let link = Unmanaged<IOHIDLink>.fromOpaque(context).takeUnretainedValue()
                // Scheduled on the main run loop above.
                MainActor.assumeIsolated { link.onReport?(bytes) }
            },
            Unmanaged.passUnretained(self).toOpaque()
        )
    }

    func write(_ bytes: [UInt8]) throws {
        guard isOpen, let id = bytes.first else { throw HIDPPError.closed }
        let code = bytes.withUnsafeBufferPointer { data in
            IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(id), data.baseAddress!, data.count)
        }
        guard code == kIOReturnSuccess else {
            throw HIDPPError.write(String(format: "0x%08x", code))
        }
    }

    /// Must be called before the link is let go: IOKit holds a pointer to it until then.
    func close() {
        guard isOpen else { return }
        isOpen = false
        onReport = nil
        IOHIDDeviceRegisterInputReportCallback(device, buffer, Self.bufferSize, nil, nil)
        IOHIDDeviceUnscheduleFromRunLoop(device, CFRunLoopGetMain(), CFRunLoopMode.commonModes.rawValue)
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
        buffer.deallocate()
    }
}
