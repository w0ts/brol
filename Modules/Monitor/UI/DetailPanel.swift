import SwiftUI

/// The sub panel of one section, beside the main panel: only what that one does not show.
struct DetailPanel: View {
    let section: Section
    let reading: Reading
    let history: History
    /// nil until the first look.
    let details: Details?
    /// Without the main panel, as the battery's own one.
    var isAlone = false
    var isRestOpen = false
    var onRest: () -> Void = {}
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
            // These two stay small (the User, 2026-12-27).
            if section != .battery, section != .sensors { Card { Shortcuts(section: section, open: open) } }
        }
        .font(.system(size: 12))
        .monospacedDigit()
        .padding(8)
        .frame(width: MonitorPanel.width)
    }

    // MARK: Sections

    @ViewBuilder private var cpu: some View {
        ProcessesCard(processes: details?.processes, values: .one { Wording.percent($0, digits: 1) })
        Card { Header("LOAD", detail: details.map { $0.load.map(Wording.load).joined(separator: "  ") } ?? "") }
        Card { Header("UPTIME", detail: details?.uptime.map(Wording.uptime) ?? "") }
    }

    @ViewBuilder private var gpu: some View {
        Card {
            VStack(spacing: 4) {
                Row("Memory in Use", reading.gpu.usedBytes.map(Wording.bytes))
                Row("Memory Reserved", reading.gpu.reservedBytes.map(Wording.bytes))
                Row("Power", graphicsPower)
            }
        }
    }

    @ViewBuilder private var memory: some View {
        let total = Double(ProcessInfo.processInfo.physicalMemory)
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
        // The main panel has the startup disk.
        let local = volumes.filter { !$0.isNetwork && $0.name != reading.disk?.name }, remote = volumes.filter(\.isNetwork)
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
        ProcessesCard(processes: details?.processes, note: "Your own processes only.", values: .rates(up: "R", down: "W"))
    }

    @ViewBuilder private var network: some View {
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
        TemperaturesCard(temperatures: details?.temperatures ?? [])
        power
        ListCard(title: "AMPERAGE", items: details?.currents ?? []) { Row($0.id, Wording.measure($0)) }
        if let fans = details?.fans, !fans.isEmpty { Card { FansLine(fans: fans) } }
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
        if let power = details?.power {
            PowerCard(power: power, isMeasuring: details?.isMeasuringPower ?? false, battery: reading.battery, isRestOpen: isRestOpen, onRest: onRest)
        }
    }

    private var graphicsPower: String? {
        guard let details, !details.isMeasuringPower else { return nil }
        return details.power?.parts.first { $0.id == PowerUse.Name.graphics }.map { Self.watts($0.watts) }
    }

    private static func watts(_ value: Double) -> String { Wording.measure(.init(id: "", value: value, unit: .watts)) }

    @ViewBuilder private var battery: some View {
        if isAlone, let battery = reading.battery { Card { BatterySection(battery: battery) } }
        Card {
            VStack(spacing: 4) {
                Row("Health", Wording.percent(details?.battery?.health))
                Row("Charge Cycles", details?.battery?.cycles.map(String.init))
                Row("Temperature", Wording.degrees(details?.battery?.celsius))
            }
        }
        power
        ProcessesCard(title: "USING ENERGY", processes: details?.processes, note: "Your own apps, without graphics and display.",
                      values: .one(Self.watts))
    }
}
