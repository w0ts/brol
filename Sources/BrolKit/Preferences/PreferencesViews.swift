import SwiftUI

struct PreferencesSidebar: View {
    @Bindable var model: PreferencesModel

    var body: some View {
        List(selection: Binding(get: { model.selection }, set: { model.selection = $0 ?? .general })) {
            Label("General", systemImage: "gearshape").tag(PaneID.general)
            Section("Modules") {
                ForEach(model.modules) { module in
                    HStack {
                        Label(module.title, systemImage: module.symbol)
                        Spacer()
                        if module.failure != nil {
                            Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                                .accessibilityLabel("Could not start")
                        } else if module.isRunning {
                            Circle().fill(.green).frame(width: 7, height: 7).accessibilityLabel("On")
                        }
                    }
                    .tag(PaneID.module(module.id))
                }
            }
        }
        .listStyle(.sidebar)
    }
}

/// Title, on/off switch and permissions of the selected module.
struct ModuleHeader: View {
    let model: PreferencesModel

    var body: some View {
        if let module = model.selected {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(module.title).font(.title2.bold())
                        Text(module.summary).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Toggle(module.title, isOn: Binding(
                        get: { module.isEnabled },
                        set: { model.setModule(module.id, enabled: $0) }
                    ))
                    .toggleStyle(.switch)
                    .labelsHidden()
                    .disabled(module.isPending)
                }
                HStack {
                    Text(module.status)
                        .fixedSize(horizontal: false, vertical: true)
                        .foregroundStyle(module.failure == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(.orange))
                    if module.canRetry {
                        Button("Try Again") { model.setModule(module.id, enabled: true) }
                    }
                }
                ForEach(module.permissions, id: \.self) { permission in
                    PermissionRow(permission: permission, granted: model.granted.contains(permission), answered: model.refresh)
                }
                if let note = module.unavailableNote {
                    Text(note).foregroundStyle(.secondary).padding(.top, 12)
                }
                Divider()
            }
            .padding([.horizontal, .top], 20)
        }
    }
}

private struct PermissionRow: View {
    let permission: ModulePermission
    let granted: Bool
    let answered: () -> Void

    var body: some View {
        HStack {
            Image(systemName: granted ? "checkmark.circle.fill" : "exclamationmark.circle")
                .foregroundStyle(granted ? .green : .orange)
            Text("\(permission.title): \(granted ? "allowed" : "not allowed yet")")
            if !granted, permission.canRequest {
                Button("Allow…") {
                    Task {
                        await permission.request()
                        answered()
                    }
                }
                .controlSize(.small)
            } else if !granted, let url = permission.settingsURL {
                Button("Open System Settings") { NSWorkspace.shared.open(url) }
                    .controlSize(.small)
            }
        }
    }
}

struct GeneralPane: View {
    let model: PreferencesModel

    var body: some View {
        Form {
            Section {
                Toggle("Open Brol at login", isOn: Binding(
                    get: { model.opensAtLogin },
                    set: { _ in model.toggleOpenAtLogin() }
                ))
                Toggle(isOn: Binding(
                    get: { model.checksForUpdates },
                    set: { _ in model.toggleUpdateCheck() }
                )) {
                    Text("Check for updates")
                    Text("This is Brol \(UpdateCheck.currentVersion)")
                }
            }
            Section("Modules") {
                ForEach(model.modules) { module in
                    LabeledContent {
                        Toggle(module.title, isOn: Binding(
                            get: { module.isEnabled },
                            set: { model.setModule(module.id, enabled: $0) }
                        ))
                        .labelsHidden()
                        .disabled(module.isPending)
                    } label: {
                        Text(module.title)
                        Text(module.status)
                    }
                }
            }
        }
        .formStyle(.grouped)
    }
}
