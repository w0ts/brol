import AppKit
import BrolKit
import os

/// Mutes the Mac's input devices with a global shortcut, so it works in every call app.
///
/// One shortcut: a tap mutes and unmutes, holding it talks until the release. It is read from the default
/// `micmute.toggle`, a dictionary of `keyCode` (virtual key code) and `modifiers` (Carbon bits); ⌘§ otherwise.
@MainActor
public final class MicMuteModule: NSObject, BrolModule {
    public let id = "MicMute"
    public let title = "Mic Mute"
    public let standaloneApps = [StandaloneApp(bundleID: "com.muteem.ge", name: "Muteem")]
    public var onChange: () -> Void = {}
    public private(set) var statusImage: NSImage?
    public let symbol = "mic.slash"
    public let summary = "One shortcut for the Mac's microphone, in every call app: tap to mute, hold to talk."

    private static let log = Logger(subsystem: "io.github.w0ts.brol", category: "micmute")
    private static let shortcutKey = "micmute.toggle"

    private let defaults = UserDefaults.standard
    private let hotKeys = HotKeys()
    private var controller: MicController?
    private var watcher: InputWatcher?

    public func start() throws {
        let report: (String) -> Void = { Self.log.error("\($0, privacy: .public)") }
        let system = CoreAudioInputSystem()
        let store = DefaultsMicStateStore(defaults: defaults, report: report)
        try registerShortcut()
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
        let toggleItem = NSMenuItem(title: "\(toggleTitle)  \(shortcut.label)",
                                    action: #selector(toggle), keyEquivalent: "")
        toggleItem.target = self
        let notes = [note(for: status), unmutableNote(status), "Hold \(shortcut.label) to talk", callNote()]
        return [toggleItem] + notes.compactMap { $0 }.map(Self.label)
    }

    public func canEditSettings(whileRunning running: Bool) -> Bool { true }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.hosting(MicMuteSettingsView(module: self))
    }

    // MARK: - For the settings pane

    var shortcut: HotKeySpec {
        guard let stored = defaults.dictionary(forKey: Self.shortcutKey) else { return .standard }
        guard let spec = HotKeySpec(stored: stored) else {
            Self.log.error("unusable shortcut in \(Self.shortcutKey, privacy: .public), using the default")
            return .standard
        }
        return spec
    }

    /// nil goes back to the default. When macOS refuses the shortcut, the old one stays.
    func setShortcut(_ spec: HotKeySpec?) throws {
        let previous = defaults.dictionary(forKey: Self.shortcutKey)
        defaults.set(spec?.stored, forKey: Self.shortcutKey)
        guard controller != nil else { return }
        do {
            try registerShortcut()
        } catch {
            defaults.set(previous, forKey: Self.shortcutKey)
            try registerShortcut()
            throw error
        }
        onChange()
    }

    /// While a shortcut is being recorded, the current one must not swallow the keys.
    func suspendShortcut() {
        hotKeys.unregister()
    }

    func resumeShortcut() {
        guard controller != nil else { return }
        do {
            try registerShortcut()
        } catch {
            Self.log.error("\(error.localizedDescription, privacy: .public)")
        }
    }

    /// nil while the module is off.
    var statusText: String? {
        controller.map { controller in
            switch controller.status {
            case .live: "The microphone is live"
            case .muted: "Muted"
            case .talking: "Push-to-talk: live"
            case .partlyMuted(let names): "Muted, but still live: \(names.joined(separator: ", "))"
            case .mutedElsewhere: "Muted outside Brol"
            }
        }
    }

    /// The call apps recording right now.
    func appsUsingTheMic() -> [String] {
        do {
            return CallApps.names(capturing: try CapturingProcesses.bundleIDs())
        } catch {
            Self.log.error("cannot list recording apps: \(error.localizedDescription, privacy: .public)")
            return []
        }
    }

    // MARK: - Actions

    @objc private func toggle() {
        controller?.toggle()
        show()
    }

    private func shortcutUsed(pressed: Bool, at time: Double) {
        controller?.shortcut(pressed: pressed, at: time)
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

    private func registerShortcut() throws {
        try hotKeys.register(shortcut) { [weak self] in self?.shortcutUsed(pressed: $0, at: $1) }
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
        let apps = appsUsingTheMic()
        return apps.isEmpty ? nil : "Using the mic: \(apps.joined(separator: ", "))"
    }

    private static func label(_ text: String) -> NSMenuItem {
        let item = NSMenuItem(title: text, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }
}
