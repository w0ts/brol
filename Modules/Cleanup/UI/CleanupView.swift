import SwiftUI

struct CleanupView: View {
    let model: CleanupModel
    /// What the open question is about.
    @State private var asked: [CleanupItem] = []
    @State private var isAsking = false

    var body: some View {
        Form {
            status
            ForEach(CleanupItem.Kind.allCases, id: \.self) { kind in
                let items = model.items.filter { $0.kind == kind }
                if !items.isEmpty {
                    Section {
                        ForEach(items) { row($0) }
                    } header: {
                        Text(kind.title)
                    } footer: {
                        Text(kind.explanation).foregroundStyle(.secondary)
                    }
                }
            }
            .disabled(model.work == .deleting)
            Section("Look for projects in") {
                ForEach(model.folders, id: \.self) { folder in
                    LabeledContent((folder as NSString).abbreviatingWithTildeInPath) {
                        Button("Remove") { model.setFolders(model.folders.filter { $0 != folder }) }
                    }
                }
                Button("Add Folder…", action: addFolder)
            }
            .disabled(model.work == .deleting)
        }
        .formStyle(.grouped)
        .task { model.scanIfOld() }
        .confirmationDialog(question, isPresented: $isAsking) {
            Button("Delete", role: .destructive) { model.delete(asked) }
        } message: {
            Text(summary)
        }
    }

    private var status: some View {
        Section {
            LabeledContent(model.space?.line ?? "Free space") {
                if model.work != nil {
                    ProgressView().controlSize(.small)
                    Text(model.work == .deleting ? "Deleting…" : "Looking…").foregroundStyle(.secondary)
                } else {
                    Button("Look Again") { model.scan() }
                    Button(deleteTitle) {
                        asked = model.pickedItems
                        isAsking = true
                    }
                    .disabled(model.pickedItems.isEmpty)
                }
            }
            if let outcome = model.outcome { Label(outcome, systemImage: "checkmark.circle") }
            ForEach(model.problems, id: \.self) { problem in
                Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            }
            if model.items.isEmpty, model.work == nil, model.scanned != nil { Text("Nothing big to clean up.") }
        }
    }

    private var deleteTitle: String {
        let size = model.pickedItems.freedBytes
        return size > 0 ? "Delete \(size.formatted(.byteCount(style: .file)))…" : "Delete…"
    }

    private var question: String {
        asked.count == 1 ? "Delete this for good?" : "Delete these \(asked.count) for good?"
    }

    private var summary: String {
        // With the notes: they name what is not in git and goes along.
        let names = asked.map { $0.note.isEmpty ? $0.title : "\($0.title) (\($0.note))" }
        return names.joined(separator: "\n") + "\n\nNot to the Trash: they are gone. Brol checks each one again first."
    }

    private func row(_ item: CleanupItem) -> some View {
        HStack {
            Toggle(isOn: Binding(get: { model.picked.contains(item.id) && item.blocked == nil }, set: { model.pick(item, $0) })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.title).lineLimit(1).truncationMode(.middle)
                    Text(item.details).font(.callout).foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .disabled(item.blocked != nil)
            Spacer()
            if let bytes = item.bytes { Text(bytes.formatted(.byteCount(style: .file))).monospacedDigit() }
            if item.kind != .snapshot {
                Button("Show in Finder", systemImage: "folder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: item.path)])
                }
                .labelStyle(.iconOnly).buttonStyle(.borderless).help("Show in Finder")
            }
        }
        .help(item.kind == .snapshot ? "" : item.path)
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        guard panel.runModal() == .OK, let path = panel.url?.resolvingSymlinksInPath().path,
              !model.folders.contains(path) else { return }
        model.setFolders(model.folders + [path])
    }
}

private extension CleanupItem {
    var title: String {
        guard kind == .snapshot else { return (path as NSString).abbreviatingWithTildeInPath }
        return "Snapshot of \(changed?.formatted(date: .long, time: .shortened) ?? path)"
    }

    var details: String {
        let age = kind == .snapshot ? nil : changed.map { "changed \($0.formatted(.relative(presentation: .named)))" }
        return [blocked, age, note.isEmpty ? nil : note].compactMap { $0 }.joined(separator: " · ")
    }
}

private extension CleanupItem.Kind {
    var title: String {
        switch self {
        case .snapshot: "Time Machine on this Mac"
        case .build: "Build folders"
        case .worktree: "Merged worktrees"
        case .cache: "App caches"
        }
    }

    var explanation: String {
        switch self {
        case .snapshot: "Until it is gone, deleting older files frees no space. Your backups stay; the next one may take longer."
        case .build: "Ignored by git. The next build of the project takes longer."
        case .worktree: "Merged, with nothing uncommitted. The branch itself stays."
        case .cache: "The apps fill them again, and may have to download things again."
        }
    }
}
