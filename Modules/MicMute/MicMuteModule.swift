import AppKit
import BrolKit
import os

/// Mutes the Mac's input devices with a global shortcut, so it works in every call app.
///
/// Shortcuts are read from the defaults `micmute.toggle` and `micmute.pushToTalk`, each a dictionary of
/// `keyCode` (virtual key code) and `modifiers` (Carbon bits); Muteem's ⌃M and ⌃⌥` otherwise.
@MainActor
public final class MicMuteModule: NSObject, BrolModule {
    public let id = "MicMute"
    public let title = "Mic Mute"
    public let standaloneApps = [StandaloneApp(bundleID: "com.muteem.ge", name: "Muteem")]
    public var onChange: () -> Void = {}
    public private(set) var statusImage: NSImage?

    private static let log = Logger(subsystem: "io.github.w0ts.brol", category: "micmute")

    private let defaults = UserDefaults.standard
    private let hotKeys = HotKeys()
    private var controller: MicController?
    private var watcher: InputWatcher?

    public func start() throws {
        let report: (String) -> Void = { Self.log.error("\($0, privacy: .public)") }
        let system = CoreAudioInputSystem()
        let store = DefaultsMicStateStore(defaults: defaults, report: report)
        try hotKeys.register([
            (toggleShortcut, { @MainActor [weak self] pressed in if pressed { self?.toggle() } }),
            (talkShortcut, { @MainActor [weak self] pressed in self?.pushToTalk(held: pressed) })
        ])
        controller = MicController(system: system, store: store, report: report)
        watcher = InputWatcher(system: system, report: report) { [weak self] in self?.devicesChanged() }
        controller?.start()
        watcher?.refresh()
        show()
    }

    public func stop() {
        hotKeys.unregister()
        watcher?.stop()
        controller?.stop()
        watcher = nil
        controller = nil
        statusImage = nil
        onChange()
    }

    public func menuItems() -> [NSMenuItem] {
        guard let status = controller?.status else { return [] }
        let toggleTitle = status == .live ? "Mute Microphone" : "Unmute Microphone"
        let toggleItem = NSMenuItem(title: "\(toggleTitle)  \(toggleShortcut.label)",
                                    action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        let notes = [note(for: status), unmutableNote(status), "Hold \(talkShortcut.label) to talk", callNote()]
        return [toggleItem] + notes.compactMap { $0 }.map(Self.label)
    }

    // MARK: - Actions

    @objc private func toggle() {
        controller?.toggle()
        show()
    }

    private func pushToTalk(held: Bool) {
        controller?.pushToTalk(held: held)
        show()
    }

    private func devicesChanged() {
        // A notification can still be queued after stop().
        guard let controller else { return }
        controller.devicesChanged()
        watcher?.refresh()
        show()
    }

    private func show() {
        statusImage = controller.flatMap { MuteIcon.image(for: $0.status) }
        onChange()
    }

    // MARK: - Menu and settings

    private var toggleShortcut: HotKeySpec {
        shortcut("micmute.toggle", fallback: .defaultToggle)
    }

    private var talkShortcut: HotKeySpec {
        shortcut("micmute.pushToTalk", fallback: .defaultPushToTalk)
    }

    private func shortcut(_ key: String, fallback: HotKeySpec) -> HotKeySpec {
        guard let stored = defaults.dictionary(forKey: key) else { return fallback }
        guard let spec = HotKeySpec(stored: stored) else {
            Self.log.error("unusable shortcut in \(key, privacy: .public), using \(fallback.label, privacy: .public)")
            return fallback
        }
        return spec
    }

    private func note(for status: MicStatus) -> String? {
        switch status {
        case .partlyMuted(let names): "⚠︎ Still live: \(names.joined(separator: ", "))"
        case .mutedElsewhere: "Muted outside Brol"
        case .live, .muted, .talking: nil
        }
    }

    /// The idle devices that would stay live if an app picked them.
    private func unmutableNote(_ status: MicStatus) -> String? {
        guard status == .muted, let names = controller?.unmutable, !names.isEmpty else { return nil }
        return "Cannot be muted: \(names.joined(separator: ", "))"
    }

    private func callNote() -> String? {
        do {
            let apps = CallApps.names(capturing: try CapturingProcesses.bundleIDs())
            return apps.isEmpty ? nil : "Using the mic: \(apps.joined(separator: ", "))"
        } catch {
            Self.log.error("cannot list recording apps: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private static func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
