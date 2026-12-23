import Testing

@testable import ClaudeVoice

@Suite struct VoiceStatusTests {
    @Test func plainOnLeavesTheShellIcon() {
        let status = VoiceStatus(manualMute: false, callApp: nil, missedSession: nil, flashRed: false)
        #expect(status.icon == nil)
        #expect(status.title == "Claude voice: on")
    }

    @Test func mutedByHandOrByACallShowsTheMutedIcon() {
        let manual = VoiceStatus(manualMute: true, callApp: "Teams", missedSession: nil, flashRed: false)
        #expect(manual.icon == VoiceStatus.Icon(muted: true, red: false))
        #expect(manual.title == "Claude voice: muted")
        let call = VoiceStatus(manualMute: false, callApp: "Teams", missedSession: nil, flashRed: false)
        #expect(call.icon == VoiceStatus.Icon(muted: true, red: false))
        #expect(call.title == "Claude voice: muted, in a call (Teams)")
    }

    @Test func aMissedSentenceStaysVisibleAfterUnmuting() {
        let status = VoiceStatus(manualMute: false, callApp: nil, missedSession: "Bose session", flashRed: false)
        #expect(status.icon == VoiceStatus.Icon(muted: false, red: false))
    }

    @Test func theFlashIsRed() {
        let status = VoiceStatus(manualMute: true, callApp: nil, missedSession: "Bose session", flashRed: true)
        #expect(status.icon == VoiceStatus.Icon(muted: true, red: true))
    }
}
