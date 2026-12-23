import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct ExclusionSection: View {
    let rules: [ExclusionRule]
    let change: ([ExclusionRule]) -> Void

    var body: some View {
        Section("Right button left alone in") {
            ForEach(rules) { rule in
                row(rule)
            }
            HStack {
                Button("Add App…", action: chooseApps)
                Button("Add Window Title") { change(rules + [ExclusionRule()]) }
                Spacer()
                Text("or drag onto a window:").foregroundStyle(.secondary)
                CrosshairPicker { path, title in change(rules + [ExclusionRule(appPath: path, titleContains: title)]) }
                    .fixedSize()
            }
            Text("A rule with an app and a title needs both. Clear the title to leave the whole app alone.")
                .font(.caption).foregroundStyle(.secondary)
        }
    }

    private func row(_ rule: ExclusionRule) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                TextField("App path (any app)", text: binding(rule, \.appPath) { rule.with(appPath: $0) })
                Toggle("On", isOn: Binding(get: { rule.isEnabled }, set: { replace(rule.with(isEnabled: $0)) }))
                    .labelsHidden()
                Button("Delete", systemImage: "trash", role: .destructive) { change(rules.filter { $0.id != rule.id }) }
                    .labelStyle(.iconOnly)
            }
            TextField("Window title contains (any title)", text: binding(rule, \.titleContains) { rule.with(titleContains: $0) })
        }
        .textFieldStyle(.roundedBorder)
        .labelsHidden()
    }

    private func binding(
        _ rule: ExclusionRule, _ value: KeyPath<ExclusionRule, String>, updated: @escaping (String) -> ExclusionRule
    ) -> Binding<String> {
        Binding(get: { rule[keyPath: value] }, set: { replace(updated($0)) })
    }

    private func replace(_ next: ExclusionRule) {
        change(rules.map { $0.id == next.id ? next : $0 })
    }

    private func chooseApps() {
        let panel = NSOpenPanel()
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        change(rules + panel.urls.map { ExclusionRule(appPath: $0.path) })
    }
}
