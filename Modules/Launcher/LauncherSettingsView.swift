import SwiftUI

struct LauncherSettingsView: View {
    let session: LauncherSession
    /// Bumped after a change: the preferences and the session are not observable.
    @State private var revision = 0

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            form(at: context.date, revision: revision)
        }
    }

    private func form(at _: Date, revision _: Int) -> some View {
        Form {
            Section("Opening") {
                Picker("Open with", selection: trigger) {
                    ForEach(Trigger.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Toggle("Fast mode: hold Caps Lock, type, let go", isOn: fastMode)
                warnings
            }
            picks
        }
        .formStyle(.grouped)
    }

    private var trigger: Binding<Trigger> {
        Binding(get: { Preferences.trigger }, set: {
            Preferences.trigger = $0
            session.registerHotKeys()
            revision += 1
        })
    }

    private var fastMode: Binding<Bool> {
        Binding(get: { Preferences.fastMode }, set: {
            Preferences.fastMode = $0
            revision += 1
        })
    }

    @ViewBuilder private var warnings: some View {
        if Preferences.trigger.usesCommandSpace, SpotlightShortcut.ownsCommandSpace {
            LabeledContent("⚠︎ Spotlight still uses ⌘ Space") {
                Button("Keyboard Settings…") { NSWorkspace.shared.open(SpotlightShortcut.settingsURL) }
            }
        }
        ForEach(session.refusedKeys, id: \.self) { Text("⚠︎ \($0.title) is taken by another app") }
        if let problem = session.remapProblem {
            Text("⚠︎ Caps Lock not remapped: \(problem)")
        }
    }

    private var picks: some View {
        let learned = session.learnedPicks
        return Section("Learned picks (\(learned.count))") {
            ForEach(learned) { pick in
                LabeledContent {
                    Button("Forget", systemImage: "trash") {
                        session.forgetPick(typed: pick.typed)
                        revision += 1
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.borderless)
                } label: {
                    Text("\(pick.typed) → \(pick.appName)")
                }
            }
            Button("Forget All…") {
                session.forgetPicks()
                revision += 1
            }
            .disabled(learned.isEmpty)
        }
    }
}
