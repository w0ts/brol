import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class LauncherModule: BrolModule {
    public let id = "Launcher"
    public let title = "Launcher"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
