import SwiftUI

struct BacklightSection: View {
    let engine: LogitechEngine
    let device: LogiDevice
    let backlight: BacklightState
    /// The slider's value while it is dragged; written when let go.
    @State private var dragged: Double?

    var body: some View {
        Section("\(device.name) backlight") {
            Toggle("Backlight", isOn: change(backlight.isOn) { .on($0) })
            if backlight.supportsAutomatic {
                Toggle("Follow the room's light", isOn: change(backlight.isAutomatic) { .automatic($0) })
                    .disabled(!backlight.isOn)
            }
            if backlight.supportsLevel {
                LabeledContent("Level") {
                    Slider(
                        value: Binding(get: { dragged ?? Double(backlight.level) }, set: { dragged = $0 }),
                        in: 0...Double(backlight.levels - 1), step: 1
                    ) { editing in
                        guard !editing, let level = dragged else { return }
                        dragged = nil
                        apply(.level(Int(level)))
                    }
                    .frame(width: 220)
                }
                .disabled(!backlight.isOn)
            } else {
                Text("Software can only switch this backlight on and off. Its keys set the brightness.")
                    .foregroundStyle(.secondary)
            }
        }
        .disabled(!device.isOnline)
    }

    private func change(_ value: Bool, _ make: @escaping (Bool) -> BacklightState.Change) -> Binding<Bool> {
        Binding(get: { value }, set: { apply(make($0)) })
    }

    private func apply(_ change: BacklightState.Change) {
        Task { await engine.setBacklight(change, for: device.id) }
    }
}
