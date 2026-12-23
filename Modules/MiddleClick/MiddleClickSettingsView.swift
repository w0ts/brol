import SwiftUI

struct MiddleClickSettingsView: View {
    let module: MiddleClickModule
    @State private var settings: TapSettings

    init(module: MiddleClickModule) {
        self.module = module
        _settings = State(initialValue: module.tapSettings)
    }

    var body: some View {
        Form {
            Section("Tap") {
                slider(
                    "Longest tap", value: settings.maxDuration, in: TapPreferences.durations,
                    label: "\(Int((settings.maxDuration * 1000).rounded())) ms"
                ) { TapPreferences.settings(duration: $0, travel: settings.maxTravel) }
                slider(
                    "Finger movement allowed", value: settings.maxTravel, in: TapPreferences.travels,
                    label: "\(Int((settings.maxTravel * 100).rounded())) % of the trackpad"
                ) { TapPreferences.settings(duration: settings.maxDuration, travel: $0) }
                Button("Restore Defaults") { apply(TapSettings()) }
                    .disabled(settings == TapSettings())
            }
            if !module.conflicts.isEmpty {
                Section("macOS gestures on the same touch") {
                    ForEach(module.conflicts, id: \.self) { Text("⚠︎ \($0)") }
                }
            }
        }
        .formStyle(.grouped)
    }

    private func slider(
        _ title: String, value: Double, in range: ClosedRange<Double>, label: String,
        updated: @escaping (Double) -> TapSettings
    ) -> some View {
        LabeledContent(title) {
            HStack {
                Slider(value: Binding(get: { value }, set: { settings = updated($0) }), in: range) { editing in
                    if !editing { apply(settings) }
                }
                .frame(width: 220)
                Text(label).monospacedDigit().frame(width: 130, alignment: .leading)
            }
        }
    }

    private func apply(_ next: TapSettings) {
        settings = next
        module.setTapSettings(next)
    }
}
