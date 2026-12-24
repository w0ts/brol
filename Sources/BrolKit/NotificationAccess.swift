import AppKit
import os
import UserNotifications

/// Whether macOS shows Brol's notifications. One answer for all modules.
@MainActor
public enum NotificationAccess {
    public enum State: Sendable {
        case unknown
        case unasked
        case allowed
        /// Refused, or allowed with the style "None". Only the user can change it, in System Settings.
        case off
    }

    private static let declinedKey = "notifications.dialogDeclined"

    /// The last known answer; macOS only gives the current one asynchronously.
    public nonisolated static var state: State { known.withLock { $0 } }
    private nonisolated static let known = OSAllocatedUnfairLock(initialState: State.unknown)

    public nonisolated static let settingsURL = URL(
        string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id="
            + (Bundle.main.bundleIdentifier ?? "")
    )

    @discardableResult
    public static func refresh() async -> State {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        let current = state(of: settings.authorizationStatus, showsAlerts: settings.alertStyle != .none)
        known.withLock { $0 = current }
        return current
    }

    static func state(of status: UNAuthorizationStatus, showsAlerts: Bool) -> State {
        switch status {
        case .notDetermined: .unasked
        case .authorized where showsAlerts: .allowed
        default: .off
        }
    }

    /// macOS's own question, which it only ever shows once.
    public static func request() async {
        // An error here means "no", which the state then shows.
        _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
        await refresh()
    }

    /// Asks for what is missing: macOS's question, or after a "no" a dialog that leads to the setting. That dialog
    /// comes by itself only until it is declined; `again` shows it anyway.
    public static func ask(for title: String, reason: String, again: Bool = false) async {
        if await refresh() == .unasked { return await request() }
        let defaults = UserDefaults.standard
        guard state == .off else { return defaults.removeObject(forKey: declinedKey) }
        guard again || !defaults.bool(forKey: declinedKey) else { return }
        let alert = NSAlert()
        alert.messageText = "Let \(title) notify you?"
        alert.informativeText = "\(reason)\n\nNotifications are off for Brol. In System Settings, switch on "
            + "“Allow notifications” and pick Banners or Alerts."
        alert.addButton(withTitle: "Open System Settings")
        alert.addButton(withTitle: "Not Now")
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return defaults.set(true, forKey: declinedKey) }
        if let settingsURL { NSWorkspace.shared.open(settingsURL) }
    }
}
