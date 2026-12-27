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
            // The battery's own panel stays small (the User, 2026-12-27).
            if section != .battery { Card { Shortcuts(section: section, open: open) } }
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
        ProcessesCard(processes: details?.processes, values: .one { Wording.percent($0, digits: 1) })
        Card { GPUSection(gpu: reading.gpu) }
        Card { Header("LOAD", detail: details.map { $0.load.map(Wording.load).joined(separator: "  ") } ?? "") }
        Card { Header("UPTIME", detail: details?.uptime.map(Wording.uptime) ?? "") }
    }

    @ViewBuilder private var gpu: some View {
        Card { GPUSection(gpu: reading.gpu) }
        Card {
            VStack(spacing: 4) {
                Row("Memory in Use", reading.gpu.usedBytes.map(Wording.bytes))
                Row("Memory Reserved", reading.gpu.reservedBytes.map(Wording.bytes))
                Row("Clock", Wording.gigahertz(reading.gpu.gigahertz))
                Row("Power", details?.power.first.map(Wording.measure))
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
                Legend("App", Tint.blue, value: Wording.bytes(reading.memory.app * total))
                Legend("Wired", Tint.pink, value: Wording.bytes(reading.memory.wired * total))
                Legend("Compressed", Tint.amber, value: Wording.bytes(reading.memory.compressed * total))
                Legend("Free", Tint.track, value: Wording.bytes(max(0, 1 - reading.memory.used) * total))
            }
        }
        ProcessesCard(processes: details?.processes, values: .one { Wording.bytes($0) })
        Card {
            VStack(spacing: 4) {
                Row("Page Ins", details?.paging.map { Wording.rate($0.up) })
                Row("Page Outs", details?.paging.map { Wording.rate($0.down) })
            }
        }
        Card { Header("SWAP", detail: details?.swapBytes.map { Wording.bytes(Double($0)) } ?? "") }
    }

    @ViewBuilder private var disk: some View {
        let volumes = details?.volumes ?? []
        let local = volumes.filter { !$0.isNetwork }, remote = volumes.filter(\.isNetwork)
        if !local.isEmpty {
            Card {
                VStack(spacing: 7) {
                    ForEach(local.indices, id: \.self) { DiskSection(disk: local[$0]) }
                }
            }
        }
        if !remote.isEmpty {
            Card {
                VStack(spacing: 4) {
                    Header("NETWORK DISKS", detail: "")
                    ForEach(remote.indices, id: \.self) { index in
                        HStack {
                            Text(remote[index].name).lineLimit(1)
                            Spacer()
                            Bar(remote[index].used).frame(width: 80)
                        }
                        .help("\(remote[index].availableBytes.formatted(.byteCount(style: .file))) available")
                    }
                }
            }
        }
        if let rates = reading.diskRates {
            Card { FlowSection(rates: rates, names: ("Read", "Write"), history: history.disk, showsPeaks: true) }
        }
        ProcessesCard(processes: details?.processes, note: "Your own processes only.", values: .rates(up: "R", down: "W"))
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
        ProcessesCard(processes: details?.processes, values: .rates(up: "Up", down: "Down"))
    }

    @ViewBuilder private var sensors: some View {
        Card { SensorsSection(reading: reading) }
        TemperaturesCard(temperatures: details?.temperatures ?? [])
        power
        ports
        ListCard(title: "AMPERAGE", items: details?.currents ?? []) { Row($0.id, Wording.measure($0)) }
        ListCard(title: "FANS", items: details?.fans ?? []) {
            Row($0.id, "\(Int($0.speed.rounded()).formatted()) rpm", level: $0.level ?? 0)
        }
        ListCard(title: "VOLTAGE", items: details?.voltages ?? []) { Row($0.id, Wording.measure($0)) }
        Card {
            VStack(spacing: 0) {
                Header("FREQUENCY", detail: "")
                if let clock = Wording.gigahertz(reading.cpu.efficiencyGigahertz) { Row("CPU Efficiency Cores", clock) }
                Row("CPU Performance Cores", Wording.gigahertz(reading.cpu.performanceGigahertz) ?? "Asleep")
                Row("Graphics", Wording.gigahertz(reading.gpu.gigahertz) ?? "Asleep")
            }
        }
    }

    @ViewBuilder private var power: some View {
        if details?.isMeasuringPower == true {
            Card {
                VStack(spacing: 0) {
                    Header("POWER", detail: "")
                    ForEach(Power.names, id: \.self) { Row($0, nil) }
                }
            }
        } else {
            ListCard(title: "POWER", items: details?.power ?? []) { Row($0.id, Wording.measure($0)) }
        }
    }

    private var ports: some View {
        ListCard(title: "USB PORTS", items: details?.ports ?? []) { port in
            Row([port.name, port.device].compactMap { $0 }.joined(separator: " · "), port.watts.map(Self.watts))
        }
    }

    private static func watts(_ value: Double) -> String { Wording.measure(.init(id: "", value: value, unit: .watts)) }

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
        power
        ports
        ProcessesCard(title: "USING ENERGY", processes: details?.processes, note: "Your own apps, without graphics and display.",
                      values: .one(Self.watts))
    }
}
