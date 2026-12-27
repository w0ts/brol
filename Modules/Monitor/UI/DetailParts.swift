import AppKit
import SwiftUI

// The building blocks only the sub panels use.

struct Row: View {
    let name: String
    let value: String?
    /// Drawn as a small ring behind the value.
    var level: Double?

    init(_ name: String, _ value: String?, level: Double? = nil) {
        self.name = name
        self.value = value
        self.level = level
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(name).lineLimit(1)
            Spacer()
            Text(Wording.styled(value ?? "–", size: 12)).lineLimit(1).truncationMode(.middle)
            if let level { Ring(level, thickness: 2).frame(width: 12, height: 12) }
        }
    }
}

/// A titled list; left out when it is empty.
struct ListCard<Item: Identifiable, Content: View>: View {
    let title: String
    var detail = ""
    let items: [Item]
    @ViewBuilder let row: (Item) -> Content

    var body: some View {
        if !items.isEmpty {
            Card {
                VStack(spacing: 0) {
                    Header(title, detail: detail)
                    ForEach(items, content: row)
                }
            }
        }
    }
}

/// All fans on one line.
struct FansLine: View {
    let fans: [Details.Fan]

    var body: some View {
        HStack(spacing: 5) {
            Text("FANS").foregroundStyle(Tint.blue)
            Spacer(minLength: 0)
            ForEach(fans) { fan in
                Text(fan.id.replacing(" Fan", with: "")).foregroundStyle(.secondary).padding(.leading, 6)
                Text(Int(fan.speed.rounded()).formatted())
                Ring(fan.level ?? 0, thickness: 2).frame(width: 12, height: 12)
            }
            Text("rpm").foregroundStyle(.secondary)
        }
        .lineLimit(1)
    }
}

/// A line for each kind of sensor: the coolest, the mean and the hottest.
struct TemperaturesCard: View {
    private static let column: CGFloat = 36
    let temperatures: [Details.Temperature]

    var body: some View {
        if !temperatures.isEmpty {
            Card {
                VStack(spacing: 0) {
                    line(Text("TEMPERATURE").foregroundStyle(Tint.blue), "Min", "Mean", "Max", level: nil)
                    ForEach(temperatures) { group in
                        line(Text(group.id), Wording.degrees(group.range?.lowerBound), Wording.degrees(group.mean) ?? "Asleep",
                             Wording.degrees(group.range?.upperBound), level: (group.mean ?? 0) / 100)
                    }
                }
            }
        }
    }

    private func line(_ name: some View, _ low: String?, _ mean: String, _ high: String?, level: Double?) -> some View {
        HStack(spacing: 0) {
            name.lineLimit(1)
            Spacer(minLength: 4)
            Text(low ?? "").foregroundStyle(.secondary).frame(width: Self.column, alignment: .trailing)
            Text(mean).fixedSize().frame(width: Self.column, alignment: .trailing)
            Text(high ?? "").foregroundStyle(.secondary).frame(width: Self.column, alignment: .trailing)
            // Without a level only the room for it, so that the columns line up.
            Ring(level ?? 0, thickness: 2).frame(width: 12, height: 12).padding(.leading, 6).opacity(level == nil ? 0 : 1)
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

struct ProcessesCard: View {
    enum Values {
        case one((Double) -> String?)
        /// Titles of the two columns for `Reading.Rates`.
        case rates(up: String, down: String)
    }

    private static let column: CGFloat = 52
    var title = "PROCESSES"
    /// nil while two looks to compare are still missing.
    let processes: [ProcessUse]?
    var note: String?
    let values: Values

    var body: some View {
        Card {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 0) {
                    Text(title).foregroundStyle(Tint.blue)
                    Spacer()
                    if case let .rates(up, down) = values {
                        Text(up).frame(width: Self.column, alignment: .trailing)
                        Text(down).frame(width: Self.column, alignment: .trailing)
                    }
                }
                if let processes {
                    ForEach(processes, content: row)
                    if processes.isEmpty { Text("None active").foregroundStyle(.secondary) }
                } else {
                    Text("Measuring…").foregroundStyle(.secondary)
                }
                if let note { Text(note).font(.system(size: 10)).foregroundStyle(.secondary) }
            }
        }
    }

    private func row(_ process: ProcessUse) -> some View {
        HStack(spacing: 0) {
            Image(nsImage: Icons.icon(of: process.appPath ?? process.path)).resizable().frame(width: 14, height: 14)
            Text(process.name).lineLimit(1).truncationMode(.tail).padding(.leading, 5)
            Spacer(minLength: 4)
            switch values {
            case let .one(text): Text(Wording.styled(text(process.value) ?? "–", size: 12))
            case .rates:
                Text(Wording.short(process.rates?.up ?? 0)).frame(width: Self.column, alignment: .trailing)
                Text(Wording.short(process.rates?.down ?? 0)).frame(width: Self.column, alignment: .trailing)
            }
        }
    }
}

/// Opens the tools that tell more.
struct Shortcuts: View {
    let section: Section
    let open: (URL) -> Void

    private var apps: [URL] {
        let own = switch section {
        case .disk: "Applications/Utilities/Disk Utility"
        case .network: "Library/CoreServices/Applications/Wireless Diagnostics"
        default: "Applications/Utilities/System Information"
        }
        return ["Applications/Utilities/Activity Monitor", "Applications/Utilities/Console", "Applications/Utilities/Terminal",
                own, "Applications/System Settings"]
            .map { URL(fileURLWithPath: "/System/\($0).app") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    var body: some View {
        HStack {
            ForEach(apps, id: \.self) { app in
                let name = app.deletingPathExtension().lastPathComponent
                Button { open(app) } label: {
                    Image(nsImage: Icons.icon(of: app.path)).resizable().frame(width: 20, height: 20)
                }
                .buttonStyle(.plain)
                .help(name)
                .accessibilityLabel(name)
                .frame(maxWidth: .infinity)
            }
        }
    }
}
