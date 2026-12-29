import SwiftUI

struct MurmurationSettingsView: View {
    let module: MurmurationModule

    /// Goes through the module, so that a running picture follows.
    private var choices: Binding<MurmurationChoices> {
        Binding(get: { module.settings.choices }, set: { module.choose($0) })
    }

    var body: some View {
        Form {
            Section {
                Picker("Connection", selection: choices.connection) {
                    ForEach(MurmurationConnection.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                Picker("Screen", selection: choices.screen) {
                    Text("Main Screen").tag(String?.none)
                    ForEach(MurmurationModule.screens) { Text($0.name).tag(String?.some($0.id)) }
                    if let missing { Text("Not connected now").tag(String?.some(missing)) }
                }
            } footer: {
                Text("Automatic uses USB when the cable is connected, otherwise Wi-Fi.").foregroundStyle(.secondary)
            }
            Section {
                LabeledContent {
                    Button("Forget") { module.forgetGoggles() }.disabled(!module.settings.canForget)
                } label: {
                    Text("Paired goggles")
                    Text("New pairing code required for Wi-Fi.")
                }
            }
        }
        .formStyle(.grouped)
    }

    private var missing: String? {
        module.settings.choices.screen.flatMap { id in MurmurationModule.screens.contains { $0.id == id } ? nil : id }
    }
}
