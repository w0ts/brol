import AppKit
import Defaults
import KeyboardShortcuts

/// Starts and halts the parts of Maccy that act on the system: clipboard watching, hotkey, key monitor, windows.
/// Only call it after `MaccyData.configure` and `DataPreflight.check`.
final class MaccyEngine {
    private let delegate = AppDelegate()
    private let localShortcuts: [KeyboardShortcuts.Name] = [.delete, .pin, .togglePreview]
    private var intervalTask: Task<Void, Never>?
    private var shortcutObserver: (any NSObjectProtocol)?

    /// `showSettings` is what Maccy's own "Preferences…" (and ⌘, in the history) does inside Brol.
    init(showSettings: @escaping () -> Void) {
        delegate.showSettings = showSettings
    }

    func start() {
        ShortcutMirror.copy(from: MaccyData.preferences, to: .standard)
        AppState.shared.appDelegate = delegate
        // These three work inside the popup only; upstream keeps them from being global hotkeys.
        KeyboardShortcuts.disable(localShortcuts)
        observeShortcutChanges()

        // Copies made while the module was off (or by Maccy itself) are not recorded now.
        Clipboard.shared.changeCount = NSPasteboard.general.changeCount
        Clipboard.shared.clearHooks()
        Clipboard.shared.onNewCopy { History.shared.add($0) }
        Clipboard.shared.start()
        intervalTask = Task {
            for await _ in Defaults.updates(.clipboardCheckInterval, initial: false) {
                Clipboard.shared.restart()
            }
        }

        AppState.shared.popup.initEventsMonitor()
        KeyboardShortcuts.enable(.popup)
        _ = delegate.panel
        // The popup's view loads the history only when first built; the store may have changed since.
        Task {
            do {
                try await History.shared.load()
            } catch {
                NSLog("Brol clipboard: the history could not be loaded: %@", error.localizedDescription)
            }
        }
    }

    func halt() {
        intervalTask?.cancel()
        intervalTask = nil
        Clipboard.shared.stop()
        Clipboard.shared.clearHooks()

        // Closing re-enables the popup hotkey, so disable it afterwards.
        delegate.panel.close()
        KeyboardShortcuts.disable([.popup] + localShortcuts)
        AppState.shared.popup.deinitEventsMonitor()
        if let shortcutObserver { NotificationCenter.default.removeObserver(shortcutObserver) }
        shortcutObserver = nil
    }

    func togglePopup() {
        delegate.panel.toggle(height: AppState.shared.popup.height)
    }

    private func observeShortcutChanges() {
        shortcutObserver = NotificationCenter.default.addObserver(
            forName: Notification.Name("KeyboardShortcuts_shortcutByNameDidChange"),
            object: nil,
            queue: .main
        ) { [localShortcuts] notification in
            guard let name = notification.userInfo?["name"] as? KeyboardShortcuts.Name,
                  ShortcutMirror.names.contains(name.rawValue) else { return }
            MainActor.assumeIsolated {
                ShortcutMirror.copy(from: .standard, to: MaccyData.preferences)
                if localShortcuts.contains(name) { KeyboardShortcuts.disable(name) }
            }
        }
    }
}
