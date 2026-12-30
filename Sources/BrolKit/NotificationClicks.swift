import UserNotifications

/// Opens the pane of the module that sent a notification when the user clicks it.
/// A module's notifications are called "<its id in lower case>.<what it is about>".
@MainActor
public final class NotificationClicks: NSObject, UNUserNotificationCenterDelegate {
    private let modules: [String]
    private let open: @MainActor (PaneID) -> Void

    public init(modules: [String], open: @escaping @MainActor (PaneID) -> Void) {
        self.modules = modules
        self.open = open
    }

    /// Call before the app has finished launching, or the click that launched it is lost.
    public func listen() {
        UNUserNotificationCenter.current().delegate = self
    }

    public nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        // Not the async form: that one can answer macOS off the main thread.
        defer { completionHandler() }
        guard response.actionIdentifier == UNNotificationDefaultActionIdentifier else { return }
        let identifier = response.notification.request.identifier
        Task { @MainActor in clicked(identifier) }
    }

    private func clicked(_ identifier: String) {
        guard let pane = Self.pane(for: identifier, modules: modules) else { return }
        open(pane)
    }

    nonisolated static func pane(for identifier: String, modules: [String]) -> PaneID? {
        let sender = identifier.prefix { $0 != "." }.lowercased()
        return modules.first { $0.lowercased() == sender }.map(PaneID.module)
    }
}
