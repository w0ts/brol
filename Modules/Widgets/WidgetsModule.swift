import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class WidgetsModule: BrolModule {
    public let id = "Widgets"
    public let title = "Widgets"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
