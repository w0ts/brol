import Foundation
import IOKit

/// Lookups in the I/O Registry.
enum Registry {
    /// `read` for every service of a class.
    static func services<Value>(_ name: String, read: (io_registry_entry_t) -> Value?) -> [Value] {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &iterator) == kIOReturnSuccess else {
            return []
        }
        return collect(iterator, read)
    }

    static func children<Value>(ofPath path: String, read: (io_registry_entry_t) -> Value?) -> [Value] {
        let parent = IORegistryEntryFromPath(kIOMainPortDefault, path)
        guard parent != 0 else { return [] }
        defer { IOObjectRelease(parent) }
        var iterator: io_iterator_t = 0
        guard IORegistryEntryGetChildIterator(parent, kIODeviceTreePlane, &iterator) == kIOReturnSuccess else { return [] }
        return collect(iterator, read)
    }

    static func property(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntryCreateCFProperty(entry, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
    }

    /// The same, looked up through the entry's parents.
    static func inherited(_ key: String, of entry: io_registry_entry_t) -> Any? {
        IORegistryEntrySearchCFProperty(entry, kIOServicePlane, key as CFString, kCFAllocatorDefault,
                                        IOOptionBits(kIORegistryIterateRecursively | kIORegistryIterateParents))
    }

    private static func collect<Value>(_ iterator: io_iterator_t, _ read: (io_registry_entry_t) -> Value?) -> [Value] {
        defer { IOObjectRelease(iterator) }
        var found: [Value] = []
        while case let entry = IOIteratorNext(iterator), entry != 0 {
            defer { IOObjectRelease(entry) }
            if let value = read(entry) { found.append(value) }
        }
        return found
    }
}
