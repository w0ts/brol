import SwiftUI

/// Junk that is still backed up, with a button for each choice.
struct ExcludesSection: View {
    let model: ExcludesModel
    @State private var asked: ExcludeGap?
    @State private var deleting: OldCopies?

    var body: some View {
        // First, so that the reason is next to the button that did not work.
        if model.isBusy || !model.problems.isEmpty {
            Section {
                if model.isBusy { ProgressView("Working…").controlSize(.small) }
                ForEach(model.problems, id: \.self) { problem in
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            } header: {
                if !model.problems.isEmpty { Text("That did not work") }
            }
        }
        if !model.gaps.isEmpty {
            Section {
                ForEach(model.gaps) { row($0) }
            } header: {
                Text("Probably not worth backing up")
            } footer: {
                Text("Found by the weekly audit. Keep only stops it from being listed here.").foregroundStyle(.secondary)
            }
            .disabled(model.isBusy)
            .confirmationDialog(
                "Exclude \(name(asked?.path))?", isPresented: isShown($asked), presenting: asked
            ) { gap in
                Button("Exclude", role: .destructive) { model.exclude(gap) }
            } message: { gap in
                Text("The next sync deletes its copy from the cloud for good, without a trash. The folder on this Mac stays.\n\n\(gap.path)")
            }
        }
        if !model.copies.isEmpty {
            Section {
                ForEach(model.copies) { row($0) }
            } header: {
                Text("Old copies on other machines")
            } footer: {
                Text("Excluded now, but Syncthing never deletes what it already copied.").foregroundStyle(.secondary)
            }
            .disabled(model.isBusy)
            .confirmationDialog(
                "Delete these copies for good?", isPresented: isShown($deleting), presenting: deleting
            ) { old in
                Button("Delete", role: .destructive) { model.delete(old) }
            } message: { old in
                Text(old.replicas.map { "\($0.name): \($0.path)/\(old.folder.relative)" }.joined(separator: "\n\n")
                    + "\n\nThe folder on this Mac stays.")
            }
        }
    }

    private func row(_ gap: ExcludeGap) -> some View {
        LabeledContent {
            Button("Keep") { model.keep(gap) }.help("Goes on being backed up, and is not listed any more")
            Button(gap.inRclone ? "Exclude…" : "Exclude") {
                // Only rclone deletes something by itself, so only then is there something to confirm.
                if gap.inRclone { asked = gap } else { model.exclude(gap) }
            }
        } label: {
            label(gap.path, "\(gap.size) · \(gap.reason) · still in \(gap.tools.joined(separator: ", "))")
        }
    }

    private func row(_ old: OldCopies) -> some View {
        let size = old.bytes.formatted(.byteCount(style: .file))
        return LabeledContent {
            Button("Leave") { model.forget(old) }.help("Leaves the copies there, and does not list them any more")
            Button("Delete…") { deleting = old }
        } label: {
            label(old.id, "about \(size) each on \(old.replicas.map(\.name).joined(separator: ", "))")
        }
    }

    private func label(_ path: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text((path as NSString).abbreviatingWithTildeInPath).lineLimit(1).truncationMode(.middle).help(path)
            Text(detail).font(.caption).foregroundStyle(.secondary)
        }
    }

    private func name(_ path: String?) -> String { ((path ?? "") as NSString).lastPathComponent }

    private func isShown<Item>(_ item: Binding<Item?>) -> Binding<Bool> {
        Binding(get: { item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })
    }
}
