import UserNotifications

/// The macOS notification for a low battery. Needs the app bundle, so it is only made while the app runs.
@MainActor
final class LowBatteryNotifier {
    func requestPermission() {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, error in
            if let error { logitechLog("notifications: \(error.localizedDescription)") }
        }
    }

    func warn(about device: LogiDevice) {
        let content = UNMutableNotificationContent()
        content.title = "\(device.name): battery low"
        content.body = device.battery?.percent.map { "\($0) % left. Charge it soon." } ?? "Charge it soon."
        content.sound = .default
        let request = UNNotificationRequest(identifier: "logitech.\(device.name)", content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request) { error in
            if let error { logitechLog("notification: \(error.localizedDescription)") }
        }
    }
}
