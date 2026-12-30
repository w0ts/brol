import SwiftUI

/// What the checks found, first in the pane: a click on a notification leads here.
struct StatusSection: View {
    let engine: BackupsEngine
    @State private var isStarting = false
    @State private var failure: String?

    var body: some View {
        Section("Status") {
            if engine.findings.isEmpty {
                Text(engine.isChecking ? "Checking…" : "Nothing is checked yet. Set it up below.")
                    .foregroundStyle(.secondary)
            }
            // By place: two servers may have the same name, and so the same id.
            ForEach(Array(engine.findings.worstFirst.enumerated()), id: \.offset) { row($0.element) }
            if let failure { Text(failure).foregroundStyle(.red) }
            HStack {
                if engine.isChecking || isStarting { ProgressView().controlSize(.small) }
                Spacer()
                if engine.local.needsDiskAccess { Button("Allow Full Disk Access…", action: BackupsLinks.openDiskAccess) }
                if let report = engine.local.auditReport {
                    Button("Open Excludes Report") { BackupsLinks.open(report) }
                }
                if !engine.config.sync.log.isEmpty {
                    Button("Open Sync Log") { BackupsLinks.open(engine.config.sync.log) }
                }
                Button("Check Now") { engine.checkNow() }.disabled(engine.isChecking)
                if engine.canBackUpNow { Button("Back Up Now", action: backUp).disabled(isStarting) }
            }
        }
    }

    private func row(_ finding: Finding) -> some View {
        Label {
            VStack(alignment: .leading, spacing: 2) {
                Text(finding.name)
                Text(finding.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
        } icon: {
            Image(systemName: finding.level.symbol).foregroundStyle(finding.level.color)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(finding.line)
    }

    private func backUp() {
        isStarting = true
        failure = nil
        Task {
            do { try await engine.backUpNow() } catch { failure = error.localizedDescription }
            isStarting = false
        }
    }
}

private extension Finding.Level {
    var symbol: String {
        switch self {
        case .good: "checkmark.circle.fill"
        case .busy: "arrow.triangle.2.circlepath"
        case .unknown: "questionmark.circle"
        case .notice: "info.circle"
        case .problem: "exclamationmark.triangle.fill"
        }
    }

    var color: Color {
        switch self {
        case .good: .green
        case .busy: .blue
        case .unknown, .notice: .secondary
        case .problem: .orange
        }
    }
}
