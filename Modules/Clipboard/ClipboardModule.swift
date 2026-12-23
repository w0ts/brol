import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class ClipboardModule: BrolModule {
    public let id = "Clipboard"
    public let title = "Clipboard"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
