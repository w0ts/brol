import AppKit
import SwiftUI

struct GesturesSettingsView: View {
    let module: GesturesModule
    @State private var settings: GestureSettings
    @State private var recorder = KeyRecorder()
    @State private var redrawing: UUID?
    @State private var report: String?

    init(module: GesturesModule) {
        self.module = module
        _settings = State(initialValue: module.settings)
    }

    var body: some View {
        Form {
            Section("Gestures") {
                if settings.gestures.isEmpty { Text("No gestures yet.").foregroundStyle(.secondary) }
                ForEach(settings.gestures) { gesture in
                    GestureRow(
                        gesture: gesture, recorder: recorder, change: replace,
                        redraw: { redrawing = gesture.id },
                        delete: { apply(settings.with(gestures: settings.gestures.filter { $0.id != gesture.id })) }
                    )
                }
            }
            Section(redrawn.map { "New shape for “\($0.name)”" } ?? "New gesture") {
                GestureEditor(
                    redrawing: redrawn, others: settings.gestures.filter { $0.id != redrawing }, recorder: recorder,
                    save: save, cancel: { redrawing = nil }
                )
                .id(redrawing)
            }
            ExclusionSection(rules: settings.exclusions) { apply(settings.with(exclusions: $0)) }
            Section("BetterTouchTool") {
                Button("Import from BetterTouchTool…", action: importFromBTT)
                if let report { Text(report).font(.callout).textSelection(.enabled) }
                if isBTTRunning {
                    Text("⚠︎ BetterTouchTool is running. Switch its drawn gestures off, or both will react to the same drag.")
                        .foregroundStyle(.orange)
                }
            }
        }
        .formStyle(.grouped)
        .onDisappear { recorder.cancel() }
    }

    private var redrawn: Gesture? { settings.gestures.first { $0.id == redrawing } }

    private var isBTTRunning: Bool {
        !NSRunningApplication.runningApplications(withBundleIdentifier: "com.hegenberg.BetterTouchTool").isEmpty
    }

    private func apply(_ next: GestureSettings) {
        settings = next
        module.save(next)
    }

    private func replace(_ gesture: Gesture) {
        apply(settings.with(gestures: settings.gestures.map { $0.id == gesture.id ? gesture : $0 }))
    }

    private func save(_ gesture: Gesture) {
        if settings.gestures.contains(where: { $0.id == gesture.id }) {
            replace(gesture)
        } else {
            apply(settings.with(gestures: settings.gestures + [gesture]))
        }
    }

    private func importFromBTT() {
        do {
            guard let store = BTTStore.newestStore(in: BTTStore.folder) else { throw BTTStoreError.notFound }
            let found = BTTImport.convert(try BTTStore.rows(copying: store))
            let merged = BTTImport.merge(found.gestures, into: settings.gestures)
            let added = merged.count - settings.gestures.count
            let corner = merged.dropFirst(settings.gestures.count).contains { $0.name == "up then right" }
            apply(settings.with(gestures: merged))
            let skipped = found.skipped.map { "\nNot imported: \($0)" }.joined()
            let note = corner ? "\nMaximize Window is drawn as up, then right: its old shape is taken." : ""
            report = "Added \(added) of \(found.gestures.count) gestures.\(note)\(skipped)"
        } catch {
            report = error.localizedDescription
        }
    }
}
