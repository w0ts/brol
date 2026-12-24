import AppKit
import WidgetKit
import os

/// Everything the running voice switch holds; made at module start, undone by `stop`.
@MainActor
final class VoiceSession {
    private let log = Logger(subsystem: "io.github.w0ts.brol", category: "claude-voice")
    private let calls = CallDetector()
    private let missed = MissedAlerts()
    private let replies = VoiceReplies()
    private let banners = SpokenBanners()
    private let marker = MarkerProcess()
    let preview = VolumePreview()
    private var watcher: DirectoryWatcher?
    private var pollTimer: Timer?
    private var shownManualMute: Bool?
    private let onChange: () -> Void

    init(onChange: @escaping () -> Void) throws {
        self.onChange = onChange
        try marker.ensureRunning()
        calls.onChange = { [weak self] in
            guard let self else { return }
            if calls.callApp != nil { replies.interrupt() }   // voice-say stops its own sentence
            refresh()
        }
        missed.onChange = { [weak self] in self?.refresh() }
        watcher = DirectoryWatcher(directory: MuteState.directoryURL) { [weak self] in self?.refresh() }
        if watcher == nil {
            log.error("cannot watch \(MuteState.directoryURL.path, privacy: .public); polling only")
        }
        // Belt and braces: a slow poll in case an event is missed.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.poll() }
        }
        calls.start()
        missed.start()
        replies.start()
        banners.start()
        refresh()
    }

    func stop() {
        calls.onChange = {}
        missed.onChange = {}
        pollTimer?.invalidate()
        pollTimer = nil
        watcher = nil
        calls.stop()   // removes the in-call file
        missed.stop()
        replies.stop()
        banners.stop()
        marker.stop()
    }

    var status: VoiceStatus {
        VoiceStatus(manualMute: MuteState.isMuted, callApp: calls.callApp,
                    missedSession: missed.badge, flashRed: missed.isRed)
    }

    var recentlyMissed: [MissedAlerts.Missed] { missed.recent }
    var mutesDuringCalls: Bool { CallDetector.isEnabled }

    /// The user opened the menu, so has seen the flash.
    func acknowledgeMissed() {
        missed.acknowledge()
    }

    func toggleMute() {
        let muted = !MuteState.isMuted
        change(muted ? "mute Claude" : "unmute Claude") {
            try MuteState.setMuted(muted)
            if !muted { NSSound(named: "Pop")?.play() }   // audible proof that the voice is back
        }
    }

    func toggleCallMute() {
        change("change “Mute during calls”") { try calls.setEnabled(!CallDetector.isEnabled) }
    }

    func toggleReplies() {
        change("change “Voice replies”") { try ReplySettings.setEnabled(!ReplySettings.isEnabled) }
    }

    func toggleReadback() {
        change("change “Read back before sending”") { try ReplySettings.setReadsBack(!ReplySettings.readsBack) }
    }

    func setVolume(_ percent: Int) {
        do {
            try VoiceVolume.setPercent(percent)
        } catch {
            log.error("could not save the volume: \(error.localizedDescription, privacy: .public)")
        }
    }

    private func poll() {
        do {
            try marker.ensureRunning()
        } catch {
            log.error("\(error.localizedDescription, privacy: .public)")
        }
        refresh()
        replies.poll()
        missed.collect(flash: true)
        banners.collect()
    }

    private func refresh() {
        let manual = MuteState.isMuted
        if manual != shownManualMute {
            shownManualMute = manual
            ControlCenter.shared.reloadControls(ofKind: MuteState.controlKind)
        }
        onChange()
    }

    private func change(_ what: String, _ action: () throws -> Void) {
        do {
            try action()
            refresh()
        } catch {
            log.error("could not \(what, privacy: .public): \(error.localizedDescription, privacy: .public)")
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = "Could not \(what)"
            alert.informativeText = error.localizedDescription
            NSApp.activate()
            alert.runModal()
        }
    }
}
