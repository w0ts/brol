import SwiftUI

struct BackupsSettingsView: View {
    private static let ages = 6...336
    let engine: BackupsEngine
    @State private var draft: BackupsConfig
    @State private var failure: String?

    init(engine: BackupsEngine) {
        self.engine = engine
        _draft = State(initialValue: engine.config)
    }

    var body: some View {
        Form {
            StatusSection(engine: engine)
            ExcludesSection(model: engine.excludes)
            Section("This Mac") {
                Toggle("Check Time Machine", isOn: $draft.timeMachine)
                TextField("Syncthing settings", text: $draft.syncthing, prompt: Text("its config.xml, to check it"))
                TextField("Sync log", text: $draft.sync.log, prompt: Text("~/path/to/backup.log"))
                TextField("Sync job (launchd label)", text: $draft.sync.job, prompt: Text("for Back Up Now"))
                Stepper(
                    "Warn when the last sync is older than \(draft.sync.maxAgeHours) h",
                    value: $draft.sync.maxAgeHours, in: Self.ages, step: 6
                )
                TextField("Excludes audit summary", text: $draft.auditSummary, prompt: Text("optional"))
                TextField("Excludes audit settings", text: $draft.auditSettings, prompt: Text("optional, to fix what it finds"))
            }
            Section {
                ForEach($draft.servers) { $server in row($server) }
                Button("Add Server") { draft.servers += [BackupsConfig.Server()] }
                TextField("Command", text: $draft.serverCommand, axis: .vertical).lineLimit(1...4)
            } header: {
                Text("Servers")
            } footer: {
                Text("Run over ssh every six hours. Each line it prints is a problem, except lines starting with ✓.")
                    .foregroundStyle(.secondary)
            }
            Section("Also send to InfluxDB") {
                TextField("Write addresses", text: urls, prompt: Text("separated by spaces"))
                TextField("Series for the sync's age", text: $draft.metrics.ageSeries)
                TextField("Series for disk access", text: $draft.metrics.accessSeries)
            }
            HStack {
                if let failure { Text(failure).foregroundStyle(.red) }
                Spacer()
                Button("Revert") { draft = engine.config }
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
            .disabled(draft == engine.config)
        }
        .formStyle(.grouped)
    }

    private var urls: Binding<String> {
        Binding(
            get: { draft.metrics.urls.joined(separator: " ") },
            set: { draft.metrics.urls = $0.components(separatedBy: " ") }
        )
    }

    private func row(_ server: Binding<BackupsConfig.Server>) -> some View {
        HStack {
            TextField("Name", text: server.name, prompt: Text("Name"))
            TextField("Host", text: server.host, prompt: Text("ssh host"))
            TextField("Via", text: server.jump, prompt: Text("via (optional)"))
            Button("Remove", systemImage: "minus.circle") {
                draft.servers = draft.servers.filter { $0.id != server.wrappedValue.id }
            }
            .buttonStyle(.borderless)
        }
        .labelsHidden()
        .labelStyle(.iconOnly)
    }

    private func save() {
        var next = draft
        next.metrics.urls = draft.metrics.urls.filter { !$0.isEmpty }
        next.servers = draft.servers.filter { !$0.name.isEmpty && !$0.host.isEmpty }
        do {
            try engine.apply(next)
            draft = next
            failure = nil
        } catch {
            failure = error.localizedDescription
        }
    }
}
