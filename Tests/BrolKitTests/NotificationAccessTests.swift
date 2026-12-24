import Testing
import UserNotifications
@testable import BrolKit

@MainActor
struct NotificationAccessTests {
    @Test func aStyleOfNoneCountsAsOff() {
        #expect(NotificationAccess.state(of: .notDetermined, showsAlerts: false) == .unasked)
        #expect(NotificationAccess.state(of: .authorized, showsAlerts: true) == .allowed)
        #expect(NotificationAccess.state(of: .authorized, showsAlerts: false) == .off)
        #expect(NotificationAccess.state(of: .denied, showsAlerts: true) == .off)
    }
}
