import SwiftUI

struct VoiceSettingsView: View {
    let session: VoiceSession
    /// The volume while the slider is held; the file otherwise, which Claude and `voice-say` share.
    @State private var dragged: Double?
    /// Bumped after a change, to read the files again at once.
    @State private var revision = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            form(at: context.date, revision: revision)
        }
    }

    private func form(at _: Date, revision _: Int) -> some View {
        Form {
            Section("Voice") {
                LabeledContent("Status", value: session.status.title)
                Toggle("Mute Claude", isOn: flag({ MuteState.isMuted }, session.toggleMute))
                volume
            }
            Section("Calls") {
                Toggle("Mute during calls", isOn: flag({ session.mutesDuringCalls }, session.toggleCallMute))
                LabeledContent("Call apps") {
                    Button("Open List") { NSWorkspace.shared.open(CallDetector.appsURL) }
                }
            }
            Section("Replies") {
                Toggle("Voice replies", isOn: flag({ ReplySettings.isEnabled }, session.toggleReplies))
                Toggle("Read back before sending", isOn: flag({ ReplySettings.readsBack }, session.toggleReadback))
                    .disabled(!ReplySettings.isEnabled)
                Text("After a spoken question, Claude asks \"Reply?\" and takes your dictated answer.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }

    private var volume: some View {
        let percent = dragged ?? Double(VoiceVolume.percent)
        let range = Double(VoiceVolume.minimum)...Double(VoiceVolume.maximum)
        return LabeledContent("Claude's volume") {
            HStack {
                Slider(value: Binding(get: { percent }, set: {
                    dragged = $0
                    session.setVolume(Int($0.rounded()))
                }), in: range) { editing in
                    guard !editing else { return }
                    session.preview.play(percent: VoiceVolume.percent)
                    dragged = nil
                }
                .frame(width: 220)
                Text("\(Int(percent.rounded())) %").monospacedDigit().frame(width: 50, alignment: .trailing)
            }
        }
    }

    /// A switch over one of the files: the session flips it, and says so itself when it cannot.
    private func flag(_ read: @escaping () -> Bool, _ toggle: @escaping () -> Void) -> Binding<Bool> {
        Binding(get: read, set: { wanted in
            if wanted != read() { toggle() }
            revision += 1
        })
    }
}
