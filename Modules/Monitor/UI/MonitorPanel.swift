import SwiftUI

/// The whole panel: one card per part of the machine. Pointing at a card asks for its sub panel.
struct MonitorPanel: View {
    static let width: CGFloat = 300

    let reading: Reading
    let history: History
    var selected: Section?
    /// The section under the pointer, and its card's place on the screen.
    var onPoint: (Section, CGRect) -> Void = { _, _ in }
    @State private var pointed = 0

    var body: some View {
        VStack(spacing: 7) {
            card(.cpu) { CPUSection(cpu: reading.cpu, history: history.cpu) }
            card(.cpu, part: 1) { CoresSection(cpu: reading.cpu) }
            card(.gpu) { GPUSection(gpu: reading.gpu) }
            card(.memory) { MemorySection(memory: reading.memory) }
            if let disk = reading.disk { card(.disk) { DiskSection(disk: disk, rates: reading.diskRates, showsActivity: true) } }
            if let rates = reading.diskRates {
                card(.disk, part: 1) { FlowSection(rates: rates, names: ("Read", "Write"), history: history.disk, showsPeaks: true) }
            }
            if let rates = reading.network {
                card(.network) { FlowSection(rates: rates, names: ("Upload", "Download"), history: history.network, showsPeaks: true) }
            }
            card(.sensors) { SensorsSection(reading: reading) }
            if let battery = reading.battery { card(.battery) { BatterySection(battery: battery) } }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(8)
        .frame(width: Self.width)
    }

    /// `part` tells the cards of one section apart: only the one pointed at is outlined.
    private func card(_ section: Section, part: Int = 0, @ViewBuilder content: () -> some View) -> some View {
        Card(isSelected: selected == section && pointed == part, content: content)
            .background(PointerArea {
                pointed = part
                onPoint(section, $0)
            })
    }
}
