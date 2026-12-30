import Testing
@testable import BrolKit

struct NotificationClicksTests {
    private let modules = ["Logitech", "Backups", "Cleanup"]

    @Test(arguments: [
        ("backups.timemachine", "Backups"), ("cleanup.low", "Cleanup"), ("logitech.MX Master 3.5", "Logitech"),
    ])
    func opensThePaneOfTheModuleThatSentIt(identifier: String, module: String) {
        #expect(NotificationClicks.pane(for: identifier, modules: modules) == .module(module))
    }

    @Test(arguments: ["5B0C-11", "", "backupsold.sync"])
    func leavesOtherNotificationsAlone(identifier: String) {
        #expect(NotificationClicks.pane(for: identifier, modules: modules) == nil)
    }
}
