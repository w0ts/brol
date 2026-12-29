import BrolKit
import SwiftUI

struct MicMuteSettingsView: View {
    let module: MicMuteModule
    @State private var recorder = ShortcutRecorder()
    @State private var problem: String?
    /// Bumped after a change, to read the stored shortcut again at once.
    @State private var revision = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            form(at: context.date, revision: revision)
        }
        .onDisappear { recorder.cancel() }
    }

    private func form(at _: Date, revision _: Int) -> some View {
        Form {
            Section("Shortcut") {
                row
                if let problem {
                    Text(problem).foregroundStyle(.orange)
                }
            }
            if let status = module.statusText {
                Section("Now") {
                    LabeledContent("Microphone", value: status)
                    if !module.unmutable.isEmpty {
                        LabeledContent("Cannot be muted", value: module.unmutable.joined(separator: ", "))
                    }
                    LabeledContent("Apps using the mic", value: callApps)
                }
            }
        }
        .formStyle(.grouped)
    }

    private var callApps: String {
        let apps = module.appsUsingTheMic()
        return apps.isEmpty ? "None" : apps.joined(separator: ", ")
    }

    private var row: some View {
        LabeledContent {
            HStack {
                Button(recorder.isRecording ? "Type a shortcut…" : module.shortcut.label, action: record)
                    .frame(minWidth: 130, alignment: .trailing)
                Button("Default") { store(nil) }
                    .disabled(module.shortcut == .standard)
            }
        } label: {
            Text("Mute and talk")
            Text("Tap to mute or unmute. While muted, hold to talk.")
        }
    }

    private func record() {
        problem = nil
        // First: cancelling a recording under way registers the shortcut again.
        recorder.cancel()
        module.suspendShortcut()
        recorder.start { spec in
            if let spec { store(spec) }
            module.resumeShortcut()
        }
    }

    private func store(_ spec: HotKeySpec?) {
        problem = nil
        do {
            try module.setShortcut(spec)
        } catch {
            problem = error.localizedDescription
        }
        revision += 1
    }
}
