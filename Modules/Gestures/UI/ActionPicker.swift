import SwiftUI

/// The kind of action, and for a shortcut the button that records it.
struct ActionPicker: View {
    /// What the menu offers: a shortcut still to be recorded, or one of the fixed actions.
    private enum Choice: Hashable {
        case shortcut
        case media(MediaKey)
        case window(WindowAction)
    }

    let action: GestureAction?
    let id: UUID
    let recorder: KeyRecorder
    let change: (GestureAction?) -> Void

    var body: some View {
        Picker("Action", selection: Binding(get: { choice }, set: pick)) {
            Text("Shortcut").tag(Choice.shortcut)
            ForEach(MediaKey.allCases, id: \.self) { Text($0.label).tag(Choice.media($0)) }
            ForEach(WindowAction.allCases, id: \.self) { Text($0.label).tag(Choice.window($0)) }
        }
        .labelsHidden()
        .fixedSize()
        if choice == .shortcut {
            Button(recorder.recording == id ? "Press keys…" : action?.label ?? "Record…") {
                recorder.start(id) { change(.keys($0)) }
            }
            .frame(minWidth: 90)
        }
    }

    private var choice: Choice {
        switch action {
        case .media(let key): .media(key)
        case .window(let window): .window(window)
        case .keys, nil: .shortcut
        }
    }

    private func pick(_ next: Choice) {
        guard next != choice else { return }
        recorder.cancel()
        switch next {
        case .shortcut: change(nil)
        case .media(let key): change(.media(key))
        case .window(let window): change(.window(window))
        }
    }
}
