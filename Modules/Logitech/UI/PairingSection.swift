import SwiftUI

struct PairingSection: View {
    let engine: LogitechEngine

    var body: some View {
        Section("Pair a device with the Unifying receiver") {
            Text("""
            1. Switch the device to a free Easy-Switch channel.
            2. Press Pair.
            3. Switch the device off and on.
            Nothing is listed until it pairs.
            """)
            if !engine.hasReceiver {
                Text("No Unifying receiver is plugged in.").foregroundStyle(.secondary)
            }
            switch engine.pairing {
            case .idle: pairButton
            case .opening: running(Text("Asking the receiver…"))
            case let .searching(until):
                running(Text("Switch the device off and on now: \(Text(timerInterval: Date.now...max(until, .now)))"))
            case .paired:
                Text("Paired.")
                pairButton
            case let .failed(message):
                Text("⚠︎ \(message)")
                pairButton
            }
        }
    }

    private var pairButton: some View {
        Button("Pair") { Task { await engine.pair() } }.disabled(!engine.hasReceiver)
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
