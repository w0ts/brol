import AppKit
import BrolKit

/// The Claude Voice section of Brol's menu.
@MainActor
enum VoiceMenu {
    private static let missedLength = 60

    static func items(for session: VoiceSession) -> [NSMenuItem] {
        let status = session.status
        session.acknowledgeMissed()
        let muted = MuteState.isMuted
        let toggle = ActionItem(muted ? "Unmute" : "Mute") { session.toggleMute() }
        let volume = NSMenuItem()
        volume.view = VolumeMenuItemView(
            percent: VoiceVolume.percent,
            onChange: { session.setVolume($0) },
            onRelease: { session.preview.play(percent: $0) })

        return [ActionItem.note(status.title), toggle, callItem(session)] + missedItems(session.recentlyMissed)
            + [.separator(), volume, .separator()] + replyItems(session)
    }

    private static func callItem(_ session: VoiceSession) -> NSMenuItem {
        let item = ActionItem("Mute during calls", state: session.mutesDuringCalls) { session.toggleCallMute() }
        item.toolTip = "Silent while Teams, Slack, Zoom, FaceTime or a browser uses the mic."
        return item
    }

    private static func replyItems(_ session: VoiceSession) -> [NSMenuItem] {
        let replies = ActionItem("Voice replies", state: ReplySettings.isEnabled) { session.toggleReplies() }
        replies.toolTip = "After a spoken question, Claude asks \"Reply?\" and takes your dictated answer."
        let readback = ActionItem("Read back before sending", state: ReplySettings.readsBack) { session.toggleReadback() }
        readback.indentationLevel = 1
        // The menu enables every item that has an action.
        if !ReplySettings.isEnabled { readback.action = nil }
        return [replies, readback]
    }

    /// The sentences not spoken while muted, newest first, with their time.
    private static func missedItems(_ recent: [MissedAlerts.Missed]) -> [NSMenuItem] {
        guard !recent.isEmpty else { return [] }
        let time = DateFormatter()
        time.dateFormat = "HH:mm"
        return [ActionItem.note("Not spoken while muted")] + recent.map { entry in
            let sentence = entry.sentence.isEmpty ? entry.session : entry.sentence
            let short = sentence.count > missedLength ? String(sentence.prefix(missedLength)) + "…" : sentence
            let line = ActionItem.note("\(time.string(from: entry.date))  \(short)")
            line.toolTip = sentence
            line.indentationLevel = 1
            return line
        }
    }
}
