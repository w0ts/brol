import AppKit
import BrolKit

/// Placeholder until the module is written.
public final class ClaudeVoiceModule: BrolModule {
    public let id = "ClaudeVoice"
    public let title = "Claude Voice"
    public var onChange: () -> Void = {}

    public init() {}
    public func start() throws {}
    public func stop() {}
    public func menuItems() -> [NSMenuItem] { [] }
}
