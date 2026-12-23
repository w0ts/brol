import Foundation

typealias ContactCallback = @convention(c) (
    _ device: UnsafeMutableRawPointer?, _ records: UnsafeMutableRawPointer?,
    _ count: Int32, _ timestamp: Double, _ frame: Int32
) -> Void

struct MultitouchUnavailable: LocalizedError {
    let reason: String
    var errorDescription: String? { "Trackpad access is unavailable: \(reason)" }
}

/// The functions Brol needs from the private MultitouchSupport framework, looked up at run time so that
/// a macOS without them makes this module fail to start rather than the whole app fail to launch.
/// The signatures are those published by Kyome22/OpenMultitouchSupport; no code is taken from it.
struct MultitouchFramework {
    static let path = "/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport"

    typealias CreateList = @convention(c) () -> Unmanaged<CFArray>?
    typealias Register = @convention(c) (UnsafeMutableRawPointer, ContactCallback) -> Void
    typealias Start = @convention(c) (UnsafeMutableRawPointer, Int32) -> Int32
    typealias Stop = @convention(c) (UnsafeMutableRawPointer) -> Int32
    typealias Dimensions = @convention(c) (
        UnsafeMutableRawPointer, UnsafeMutablePointer<Int32>, UnsafeMutablePointer<Int32>
    ) -> Int32

    let createList: CreateList
    let register: Register
    let unregister: Register
    let start: Start
    let stop: Stop
    let surfaceDimensions: Dimensions

    static func load() throws -> MultitouchFramework {
        guard let handle = dlopen(path, RTLD_NOW) else {
            throw MultitouchUnavailable(reason: dlerror().map { String(cString: $0) } ?? "cannot load")
        }
        func symbol<T>(_ name: String, as type: T.Type) throws -> T {
            guard let address = dlsym(handle, name) else {
                throw MultitouchUnavailable(reason: "\(name) is missing")
            }
            return unsafeBitCast(address, to: type)
        }
        return MultitouchFramework(
            createList: try symbol("MTDeviceCreateList", as: CreateList.self),
            register: try symbol("MTRegisterContactFrameCallback", as: Register.self),
            unregister: try symbol("MTUnregisterContactFrameCallback", as: Register.self),
            start: try symbol("MTDeviceStart", as: Start.self),
            stop: try symbol("MTDeviceStop", as: Stop.self),
            surfaceDimensions: try symbol("MTDeviceGetSensorSurfaceDimensions", as: Dimensions.self)
        )
    }
}
