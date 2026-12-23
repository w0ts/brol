import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class MiddleClickModule: BrolModule {
    public let id = "MiddleClick"
    public let title = "Middle Click"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
