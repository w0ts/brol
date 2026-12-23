import SwiftUI

struct LogitechSettingsView: View {
    let engine: LogitechEngine
    @State private var removing: LogiDevice?

    var body: some View {
        Form {
            devicesSection
            pairingSections
            ForEach(engine.devices.filter { $0.backlight != nil }) { device in
                if let backlight = device.backlight {
                    BacklightSection(engine: engine, device: device, backlight: backlight)
                }
            }
            behaviourSection
        }
        .formStyle(.grouped)
        .confirmationDialog(
            "Remove \(removing?.name ?? "this device") from the receiver?",
            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
            presenting: removing
        ) { device in
            Button("Remove", role: .destructive) { Task { await engine.unpair(device.id) } }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("It stops working through the receiver until it is paired again.")
        }
        .onAppear { engine.refresh() }
    }

    private var devicesSection: some View {
        Section("Devices") {
            if engine.devices.isEmpty {
                Text("No Logitech device found").foregroundStyle(.secondary)
            }
            ForEach(engine.devices) { device in
                LabeledContent {
                    HStack {
                        Text(device.batteryText).monospacedDigit()
                        if device.isPaired {
                            Button("Remove…") { removing = device }.disabled(engine.pairing.isRunning)
                        }
                    }
                } label: {
                    Label(device.name, systemImage: symbol(for: device.kind))
                    Text(connection(of: device))
                }
            }
            if let problem = engine.problem {
                Text("⚠︎ \(problem)")
            }
        }
    }

    @ViewBuilder private var pairingSections: some View {
        ForEach(engine.receivers) { PairingSection(engine: engine, receiver: $0) }
        if engine.receivers.isEmpty {
            Section("Pair a device") {
                Text("No Unifying or Bolt receiver is plugged in.").foregroundStyle(.secondary)
            }
        }
    }

    private func connection(of device: LogiDevice) -> String {
        guard device.isPaired else { return "Bluetooth or cable" }
        let family = engine.receivers.first { $0.id == device.place.link }?.family
        return family.map { "\($0.name) receiver" } ?? "Receiver"
    }

    private var behaviourSection: some View {
        Section("Wheel and battery") {
            Toggle(isOn: Binding(
                get: { engine.settings.keepRatchet },
                set: { keep in
                    var next = engine.settings
                    next.keepRatchet = keep
                    engine.update(next)
                }
            )) {
                Text("Keep the wheel in ratchet")
                Text("SmartShift never switches to free spin. Set again when the mouse reconnects or the Mac wakes.")
            }
            Stepper(
                "Warn when a battery is at \(engine.settings.lowBatteryPercent) % or less",
                value: Binding(
                    get: { engine.settings.lowBatteryPercent },
                    set: { percent in
                        var next = engine.settings
                        next.lowBatteryPercent = percent
                        engine.update(next)
                    }
                ),
                in: LogitechSettings.thresholds, step: 5
            )
        }
    }

    private func symbol(for kind: DeviceKind) -> String {
        switch kind {
        case .keyboard: "keyboard"
        case .mouse: "computermouse"
        case .other: "dot.radiowaves.left.and.right"
        }
    }
}
