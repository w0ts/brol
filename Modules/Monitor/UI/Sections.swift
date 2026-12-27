import SwiftUI

// The content of the cards, shared by the main panel and the sub panels.

struct CPUSection: View {
    let cpu: Reading.CPU
    let history: [(user: Double, system: Double)]

    var body: some View {
        VStack(spacing: 5) {
            Header("CPU", detail: [Wording.gigahertz(cpu.gigahertz), Wording.degrees(cpu.celsius)]
                .compactMap { $0 }.joined(separator: ", "))
            LoadGraph(values: history).frame(height: 70)
                .overlay(alignment: .topLeading) {
                    if !cpu.loadAverages.isEmpty {
                        Text("Load  " + cpu.loadAverages.map(Wording.load).joined(separator: "  "))
                            .font(.system(size: 10))
                            .foregroundStyle(.secondary)
                            .padding(.trailing, 4)
                            // To stay readable over high bars.
                            .background(.background.opacity(0.7), in: .rect(cornerRadius: 3))
                            .help("Load average over 1, 5 and 15 minutes")
                    }
                }
            HStack(spacing: 14) {
                Legend("User", Tint.blue, value: Wording.percent(cpu.user))
                Legend("System", Tint.pink, value: Wording.percent(cpu.system))
            }
        }
    }
}

struct CoresSection: View {
    let cpu: Reading.CPU

    var body: some View {
        VStack(spacing: 4) {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 8), spacing: 5) {
                ForEach(cpu.cores.indices, id: \.self) { index in
                    Ring(cpu.cores[index].load, color: cpu.cores[index].kind == .efficiency ? Tint.pink : Tint.blue, thickness: 3.5)
                        .frame(width: 27, height: 27)
                }
            }
            .padding(.bottom, 2)
            if let load = cpu.load(of: .efficiency) { Legend("Efficiency Cores", Tint.pink, value: Wording.percent(load)) }
            if let load = cpu.load(of: .performance) { Legend("Performance Cores", Tint.blue, value: Wording.percent(load)) }
        }
    }
}

struct GPUSection: View {
    let gpu: Reading.GPU

    var body: some View {
        VStack(spacing: 6) {
            Header("GPU", detail: gpu.framesPerSecond.map { "\(Int($0.rounded())) FPS" } ?? "")
            HStack {
                Gauge(gpu.load, Wording.percent(gpu.load), "GPU")
                Spacer()
                Gauge(gpu.memory, Wording.percent(gpu.memory), "MEM")
                Spacer()
                Gauge(gpu.celsius.map { $0 / 100 }, Wording.degrees(gpu.celsius), "TMP")
                Spacer()
                Gauge(gpu.clock, gpu.gigahertz.map { $0.formatted(.number.precision(.fractionLength(2))) }, "GHZ")
            }
        }
    }
}

struct MemorySection: View {
    let memory: Reading.Memory

    var body: some View {
        HStack {
            Spacer()
            Gauge(memory.pressure, Wording.percent(memory.pressure), "PRESSURE", size: .large)
            Spacer()
            Gauge(parts: [
                .init(value: memory.app, color: Tint.blue),
                .init(value: memory.wired, color: Tint.pink),
                .init(value: memory.compressed, color: Tint.amber),
            ], Wording.percent(memory.used), "MEMORY", size: .large)
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

struct DiskSection: View {
    let disk: Reading.Disk
    var rates: Reading.Rates?
    var showsActivity = false

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                Ring(disk.used, thickness: 2.5)
                Text("\(Int((disk.used * 100).rounded()))").font(.system(size: 10))
            }
            .frame(width: 27, height: 27)
            VStack(alignment: .leading, spacing: 1) {
                Text(disk.name).foregroundStyle(.secondary).lineLimit(1)
                Text("\(disk.availableBytes.formatted(.byteCount(style: .file))) available")
            }
            Spacer()
            if showsActivity {
                VStack(spacing: 9) {
                    Activity(rate: rates?.up, color: Tint.pink)
                    Activity(rate: rates?.down, color: Tint.blue)
                }
            }
        }
    }
}

struct SensorsSection: View {
    let reading: Reading

    var body: some View {
        HStack {
            Gauge(reading.cpu.celsius.map { $0 / 100 }, Wording.degrees(reading.cpu.celsius),
                  Wording.gigahertz(reading.cpu.gigahertz), title: "CPU")
            Spacer()
            Gauge(reading.gpu.celsius.map { $0 / 100 }, Wording.degrees(reading.gpu.celsius),
                  Wording.gigahertz(reading.gpu.gigahertz), title: "GPU")
            if let fans = reading.fans {
                Spacer()
                Gauge(fans, Wording.percent(fans), nil, title: "FANS")
            }
        }
        .padding(.horizontal, 6)
    }
}

struct BatterySection: View {
    let battery: Reading.Battery

    var body: some View {
        VStack(spacing: 5) {
            Header("BATTERY", detail: Wording.batteryDetail(battery))
            Bar(battery.level)
        }
    }
}

extension Reading.Battery.State {
    var label: String {
        switch self {
        case .charging: "Charging"
        case .notCharging: "Not Charging"
        case .onBattery: "On Battery"
        }
    }
}
