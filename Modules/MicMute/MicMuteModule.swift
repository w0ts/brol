import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class MicMuteModule: BrolModule {
    public let id = "MicMute"
    public let title = "Mic Mute"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
