import Testing
@testable import MicMute

struct HotKeySpecTests {
    @Test func defaultsAreTheMuteemShortcuts() {
        #expect(HotKeySpec.defaultToggle == HotKeySpec(keyCode: 46, modifiers: 4096))
        #expect(HotKeySpec.defaultPushToTalk == HotKeySpec(keyCode: 50, modifiers: 6144))
        #expect(HotKeySpec.defaultToggle.label == "⌃M")
        #expect(HotKeySpec.defaultPushToTalk.label == "⌃⌥`")
    }

    @Test func readsAStoredShortcut() {
        let stored: [String: Any] = ["keyCode": 1, "modifiers": 4352]
        #expect(HotKeySpec(stored: stored) == HotKeySpec(keyCode: 1, modifiers: 4352))
        let asStrings: [String: Any] = ["keyCode": "1", "modifiers": "4352"]
        #expect(HotKeySpec(stored: asStrings) == HotKeySpec(keyCode: 1, modifiers: 4352))
    }

    @Test(arguments: [
        ["keyCode": 46], ["keyCode": 46, "modifiers": 0], ["keyCode": 500, "modifiers": 4096],
        ["keyCode": -1, "modifiers": 4096], ["keyCode": 46, "modifiers": 1]
    ])
    func refusesAnUnusableShortcut(stored: [String: Int]) {
        #expect(HotKeySpec(stored: stored) == nil)
    }
}

struct CallAppsTests {
    @Test func namesTheCallAppsHoldingTheMic() {
        let capturing = ["com.microsoft.teams2.modulehost", "com.ableton.live", "us.zoom.xos", "com.microsoft.teams2"]
        #expect(CallApps.names(capturing: capturing) == ["Teams", "Zoom"])
        #expect(CallApps.names(capturing: ["com.ableton.live"]) == [])
    }
}
