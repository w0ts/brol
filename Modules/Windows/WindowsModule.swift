import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class WindowsModule: BrolModule {
    public let id = "Windows"
    public let title = "Windows"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
