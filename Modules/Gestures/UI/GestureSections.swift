import SwiftUI

struct GestureRow: View {
    let gesture: Gesture
    let recorder: KeyRecorder
    let change: (Gesture) -> Void
    let redraw: () -> Void
    let delete: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            StrokePreview(points: gesture.templates.first ?? []).frame(width: 52, height: 40)
            TextField("Name", text: Binding(get: { gesture.name }, set: { change(gesture.renamed($0)) }))
                .labelsHidden()
                .textFieldStyle(.roundedBorder)
            Button(recorder.recording == gesture.id ? "Press keys…" : gesture.shortcut?.label ?? "Record…") {
                recorder.start(gesture.id) { change(gesture.sending($0)) }
            }
            .frame(width: 110)
            Toggle("On", isOn: Binding(get: { gesture.isEnabled }, set: { change(gesture.enabled($0)) }))
                .labelsHidden()
            Button("Redraw", systemImage: "pencil", action: redraw).labelStyle(.iconOnly)
            Button("Delete", systemImage: "trash", role: .destructive, action: delete).labelStyle(.iconOnly)
        }
    }
}

/// Draws a new gesture, or the new shape of an old one.
struct GestureEditor: View {
    /// The gesture being redrawn; nil for a new one.
    let redrawing: Gesture?
    let others: [Gesture]
    let recorder: KeyRecorder
    let save: (Gesture) -> Void
    let cancel: () -> Void

    @State private var points: [GesturePoint] = []
    @State private var name = ""
    @State private var shortcut: KeyShortcut?
    private let recorderID = UUID()

    var body: some View {
        DrawingBox(points: $points)
        if let similar {
            Text("⚠︎ Looks like “\(similar)”.").foregroundStyle(.orange)
        }
        HStack {
            if redrawing == nil {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder)
                Button(recorder.recording == recorderID ? "Press keys…" : shortcut?.label ?? "Record Shortcut…") {
                    recorder.start(recorderID) { shortcut = $0 }
                }
            } else {
                Spacer()
                Button("Cancel", action: finish)
            }
            Button(redrawing == nil ? "Add Gesture" : "Save Shape", action: commit).disabled(!isComplete)
        }
    }

    private var isDrawn: Bool { Recognizer.vector(points) != nil }

    private var isComplete: Bool {
        isDrawn && (redrawing != nil || (shortcut != nil && !name.trimmingCharacters(in: .whitespaces).isEmpty))
    }

    private var similar: String? {
        Recognizer(gestures: others).match(points)?.gesture.name
    }

    private func commit() {
        if let redrawing {
            save(redrawing.drawn(points))
        } else if let shortcut {
            save(Gesture(name: name, templates: [points], shortcut: shortcut))
        }
        finish()
    }

    private func finish() {
        points = []
        name = ""
        shortcut = nil
        cancel()
    }
}
