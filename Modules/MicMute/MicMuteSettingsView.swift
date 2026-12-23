import SwiftUI

struct MicMuteSettingsView: View {
    let module: MicMuteModule
    @State private var recorder = ShortcutRecorder()
    @State private var problem: String?
    /// Bumped after a change, to read the stored shortcuts again at once.
    @State private var revision = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            form(at: context.date, revision: revision)
        }
        .onDisappear { recorder.cancel() }
    }

    private func form(at _: Date, revision _: Int) -> some View {
        Form {
            Section("Shortcuts") {
                ForEach(MicShortcut.allCases, id: \.self, content: row)
                if let problem {
                    Text(problem).foregroundStyle(.orange)
                }
            }
            if let status = module.statusText {
                Section("Now") {
                    LabeledContent("Microphone", value: status)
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

    private func row(_ action: MicShortcut) -> some View {
        LabeledContent(action.title) {
            HStack {
                Button(recorder.recording == action ? "Type a shortcut…" : module.shortcut(for: action).label) {
                    record(action)
                }
                .frame(minWidth: 130, alignment: .trailing)
                Button("Default") { store(nil, for: action) }
                    .disabled(module.shortcut(for: action) == action.fallback)
            }
        }
    }

    private func record(_ action: MicShortcut) {
        problem = nil
        // First: cancelling a recording under way registers the shortcuts again.
        recorder.cancel()
        module.suspendShortcuts()
        recorder.start(action) { spec in
            if let spec {
                store(spec, for: action)
            }
            module.resumeShortcuts()
        }
    }

    private func store(_ spec: HotKeySpec?, for action: MicShortcut) {
        problem = nil
        guard (spec ?? action.fallback) != module.shortcut(for: action.other) else {
            problem = "That shortcut is already used by “\(action.other.title)”."
            return
        }
        do {
            try module.setShortcut(spec, for: action)
        } catch {
            problem = error.localizedDescription
        }
        revision += 1
    }
}
