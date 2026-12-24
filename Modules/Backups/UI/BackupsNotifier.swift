import BrolKit
import os
import UserNotifications

private let log = Logger(subsystem: "io.github.w0ts.brol", category: "Backups")

/// Needs the app bundle, so it is only used while the app runs.
@MainActor
final class BackupsNotifier {
    /// One notification each, so that a new one does not replace another. Returns those macOS shows.
    func tell(_ problems: [Finding]) async -> [Finding] {
        // With notifications off macOS still accepts them without an error, and shows nothing.
        guard await NotificationAccess.refresh() == .allowed else { return [] }
        var shown: [Finding] = []
        for problem in problems {
            let content = UNMutableNotificationContent()
            content.title = "Backups: \(problem.name)"
            content.body = problem.detail
            content.sound = .default
            let request = UNNotificationRequest(identifier: "backups.\(problem.id)", content: content, trigger: nil)
            do {
                try await UNUserNotificationCenter.current().add(request)
                shown += [problem]
            } catch {
                log.error("notification: \(error.localizedDescription)")
            }
        }
        return shown
    }
}
