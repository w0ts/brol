import SwiftUI

/// Pairing with one of the receivers that are plugged in.
struct PairingSection: View {
    let engine: LogitechEngine
    let receiver: LogitechEngine.Receiver

    var body: some View {
        Section("Pair a device with the \(receiver.family.name) receiver") {
            Text(steps)
            if engine.pairingLink == receiver.id {
                status
            } else {
                pairButton
            }
        }
    }

    private var steps: String {
        switch receiver.family {
        case .unifying: """
            1. Switch the device to a free Easy-Switch channel.
            2. Press Pair.
            3. Switch the device off and on.
            Nothing is listed until it pairs.
            """
        case .bolt: """
            1. Press Pair.
            2. Hold the device's Easy-Switch or connect button until its light blinks fast.
            3. Pick the device here, then confirm on the device itself.
            """
        }
    }

    @ViewBuilder private var status: some View {
        switch engine.pairing {
        case .idle: pairButton
        case .opening: running(Text("Asking the receiver…"))
        case let .searching(until):
            running(Text("Switch the device off and on now: \(remaining(until))"))
        case let .discovering(found, until):
            running(Text("Looking for devices: \(remaining(until))"))
            ForEach(found) { device in
                LabeledContent(device.name) { Button("Pair") { engine.pick(device) } }
            }
        case let .confirming(device, passkey):
            running(Text("Pairing \(device.name)…"))
            if let passkey { PasskeyView(device: device, passkey: passkey) }
        case .paired:
            Text("Paired.")
            pairButton
        case let .failed(message):
            Text("⚠︎ \(message)")
            pairButton
        }
    }

    private var pairButton: some View {
        Button("Pair") { Task { await engine.pair(on: receiver.id) } }.disabled(engine.pairing.isRunning)
    }

    private func remaining(_ until: Date) -> Text {
        Text(timerInterval: Date.now...max(until, .now))
    }

    private func running(_ text: Text) -> some View {
        HStack {
            ProgressView().controlSize(.small)
            text.monospacedDigit()
            Spacer()
            Button("Cancel") { engine.cancelPairing() }
        }
    }
}

/// What to do on the new device.
private struct PasskeyView: View {
    let device: BoltDevice
    let passkey: BoltPasskey

    var body: some View {
        switch passkey {
        case let .type(digits):
            Text("Type this on \(device.name), then press Enter:")
            Text(digits).font(.title.monospacedDigit()).textSelection(.enabled)
        case let .click(clicks):
            Text("Click this with \(device.name), then press both buttons together:")
            HStack(spacing: 6) {
                ForEach(Array(clicks.enumerated()), id: \.offset) { _, click in
                    Text(click == .left ? "L" : "R")
                        .font(.title3.bold().monospaced())
                        .frame(width: 28, height: 28)
                        .background(click == .left ? Color.blue.opacity(0.25) : Color.orange.opacity(0.35),
                                    in: .rect(cornerRadius: 6))
                }
            }
            .accessibilityElement()
            .accessibilityLabel(clicks.map { $0 == .left ? "left" : "right" }.joined(separator: ", "))
        }
    }
}
