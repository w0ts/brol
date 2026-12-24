import AppKit
import BrolKit
import os

/// Claude Voice inside Brol. It reads and writes the same `~/.claude` files as the standalone app, so only one
/// of the two may run at a time.
public final class ClaudeVoiceModule: BrolModule {
    public let id = "ClaudeVoice"
    public let title = "Claude Voice"
    public let standaloneApps = [StandaloneApp(bundleID: "io.github.hdavid.claude-code-voice", name: "Claude Voice")]
    public var onChange: () -> Void = {}
    public let symbol = "speaker.wave.2.bubble"
    public let summary = "Claude's spoken alerts: mute, volume and voice replies."
    public let permissions: [ModulePermission] = [.microphone, .speechRecognition, .notifications]

    static let standaloneID = "io.github.hdavid.claude-code-voice"

    private var session: VoiceSession?

    public init() {}

    public func start() throws {
        guard NSRunningApplication.runningApplications(withBundleIdentifier: Self.standaloneID).isEmpty else {
            throw VoiceError.standaloneRunning
        }
        session = try VoiceSession(onChange: { [weak self] in self?.onChange() })
        onChange()
    }

    public func stop() {
        session?.stop()
        session = nil
    }

    public var statusImage: NSImage? {
        session?.status.icon.map(VoiceIcon.image)
    }

    public func makeSettingsViewController() -> NSViewController? {
        session.map { SettingsControllers.hosting(VoiceSettingsView(session: $0)) }
    }

    public func menuItems() -> [NSMenuItem] {
        session.map(VoiceMenu.items) ?? []
    }
}

enum VoiceError: LocalizedError {
    case standaloneRunning

    var errorDescription: String? { "quit Claude Voice first" }
}
