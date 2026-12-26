import AppKit
import SwiftUI

/// The sub panel of one section, beside the main panel.
struct DetailPanel: View {
    let section: Section
    let reading: Reading
    let history: History
    /// nil until the first look.
    let details: Details?
    var open: (URL) -> Void = { _ in }

    var body: some View {
        VStack(spacing: 7) {
            switch section {
            case .cpu: cpu
            case .gpu: gpu
            case .memory: memory
            case .disk: disk
            case .network: network
            case .sensors: sensors
            case .battery: battery
            }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(8)
        .frame(width: MonitorPanel.width)
    }

    // MARK: Sections

    @ViewBuilder private var cpu: some View {
        Card { CPUSection(cpu: reading.cpu, history: history.cpu) }
        Card { CoresSection(cpu: reading.cpu) }
        processes { Wording.percent($0, digits: 1) }
        Card {
            VStack(spacing: 4) {
                Row("Load Average", details.map { $0.load.map { $0.formatted(.number.precision(.fractionLength(2)).grouping(.never)) }.joined(separator: "  ") })
                Row("Uptime", details?.uptime.map(Wording.uptime))
            }
        }
        Card { Shortcuts(open: open) }
    }

    @ViewBuilder private var gpu: some View {
        Card { GPUSection(gpu: reading.gpu) }
        Card {
            VStack(spacing: 4) {
                Row("Memory in Use", reading.gpu.usedBytes.map(Wording.bytes))
                Row("Memory Reserved", reading.gpu.reservedBytes.map(Wording.bytes))
                Row("Clock", Wording.gigahertz(reading.gpu.gigahertz))
                Row("Temperature", Wording.degrees(reading.gpu.celsius))
                Row("Frames per Second", reading.gpu.framesPerSecond.map { "\(Int($0.rounded()))" })
            }
        }
    }

    @ViewBuilder private var memory: some View {
        let total = Double(ProcessInfo.processInfo.physicalMemory)
        Card { MemorySection(memory: reading.memory) }
        Card {
            VStack(spacing: 4) {
                Legend("Apps", Tint.blue, value: Wording.bytes(reading.memory.app * total))
                Legend("Wired", Tint.pink, value: Wording.bytes(reading.memory.wired * total))
                Legend("Compressed", Tint.amber, value: Wording.bytes(reading.memory.compressed * total))
                Legend("Free and Cached", Tint.track, value: Wording.bytes(max(0, 1 - reading.memory.used) * total))
                Row("Swap Used", details?.swapBytes.map { Wording.bytes(Double($0)) })
            }
        }
        processes { Wording.bytes($0) }
    }

    @ViewBuilder private var disk: some View {
        ForEach(Array((details?.volumes ?? []).enumerated()), id: \.offset) { _, volume in
            Card { DiskSection(disk: volume) }
        }
        if let rates = reading.diskRates {
            Card { FlowSection(rates: rates, names: ("Read", "Write"), history: history.disk, showsPeaks: true) }
        }
        processes(note: "Your own processes only.") { Wording.rate($0) }
    }

    @ViewBuilder private var network: some View {
        if let rates = reading.network {
            Card { FlowSection(rates: rates, names: ("Upload", "Download"), history: history.network, showsPeaks: true) }
        }
        if let addresses = details?.addresses, !addresses.isEmpty {
            Card {
                VStack(spacing: 4) {
                    Header("ADDRESSES", detail: "")
                    ForEach(addresses) { Row($0.interface, $0.text) }
                }
                .textSelection(.enabled)
            }
        }
        processes { Wording.rate($0) }
    }

    @ViewBuilder private var sensors: some View {
        Card {
            VStack(spacing: 4) {
                Header("TEMPERATURES", detail: "")
                ForEach(details?.temperatures ?? []) { Row($0.id, Wording.degrees($0.celsius)) }
            }
        }
        if let fans = details?.fans, !fans.isEmpty {
            Card {
                VStack(spacing: 4) {
                    Header("FANS", detail: Wording.percent(reading.fans) ?? "")
                    ForEach(fans.indices, id: \.self) { Row("Fan \($0 + 1)", "\(Int(fans[$0].rounded())) rpm") }
                }
            }
        }
    }

    @ViewBuilder private var battery: some View {
        if let battery = reading.battery { Card { BatterySection(battery: battery) } }
        Card {
            VStack(spacing: 4) {
                if let watts = details?.battery?.watts {
                    Row(watts < 0 ? "Drawn from the Battery" : "Into the Battery", Wording.watts(abs(watts)))
                }
                Row("Power Adapter", details?.battery?.adapterWatts.map { "\($0) W" } ?? "None")
                Row("Health", Wording.percent(details?.battery?.health))
                Row("Charge Cycles", details?.battery?.cycles.map(String.init))
                Row("Temperature", Wording.degrees(details?.battery?.celsius))
            }
        }
    }

    // MARK: Processes

    private func processes(note: String? = nil, _ value: @escaping (Double) -> String?) -> some View {
        Card {
            VStack(alignment: .leading, spacing: 4) {
                Header("PROCESSES", detail: "")
                if let processes = details?.processes {
                    ForEach(processes) { ProcessRow(process: $0, value: value($0.value)) }
                    if processes.isEmpty { Text("None active").foregroundStyle(.secondary) }
                } else {
                    Text("Measuring…").foregroundStyle(.secondary)
                }
                if let note { Text(note).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
        }
    }
}

private struct Row: View {
    let name: String
    let value: String?

    init(_ name: String, _ value: String?) {
        self.name = name
        self.value = value
    }

    var body: some View {
        HStack {
            Text(name)
            Spacer()
            Text(value ?? "–").lineLimit(1).truncationMode(.middle)
        }
    }
}

/// Looked up once: the rows are drawn again every second.
@MainActor
private enum Icons {
    private static let known = NSCache<NSString, NSImage>()

    static func icon(of path: String) -> NSImage {
        if let icon = known.object(forKey: path as NSString) { return icon }
        let icon = NSWorkspace.shared.icon(forFile: path)
        known.setObject(icon, forKey: path as NSString)
        return icon
    }
}

private struct ProcessRow: View {
    let process: ProcessUse
    let value: String?

    var body: some View {
        HStack(spacing: 5) {
            Image(nsImage: Icons.icon(of: process.appPath ?? process.path))
                .resizable().frame(width: 14, height: 14)
            Text(process.name).lineLimit(1).truncationMode(.middle)
            Spacer()
            Text(value ?? "–")
        }
    }
}

/// Opens the tools that tell more.
private struct Shortcuts: View {
    private static let apps = ["Activity Monitor", "Terminal", "Console", "System Information"]
        .map { URL(fileURLWithPath: "/System/Applications/Utilities/\($0).app") }
        .filter { FileManager.default.fileExists(atPath: $0.path) }

    let open: (URL) -> Void

    var body: some View {
        HStack {
            ForEach(Self.apps, id: \.self) { app in
                let name = app.deletingPathExtension().lastPathComponent
                Button { open(app) } label: {
                    Image(nsImage: Icons.icon(of: app.path)).resizable().frame(width: 22, height: 22)
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
