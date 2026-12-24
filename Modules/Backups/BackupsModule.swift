import AppKit
import BrolKit

/// Shows whether this Mac's backups and the servers are fine, and says so when they are not.
/// It only looks: the backups themselves are made by Time Machine and a launchd job, with or without Brol.
public final class BackupsModule: BrolModule {
    public let id = "Backups"
    public let title = "Backups"
    public let permissions: [ModulePermission] = [.notifications]
    public var onChange: () -> Void = {}
    public let symbol = "externaldrive.badge.checkmark"
    public let summary = "Is everything backed up? This Mac's sync, Time Machine and your servers, with a notification when not."

    private static let settingsChecks = 90

    private var engine: BackupsEngine?
    private let notifier = BackupsNotifier()
    private var openSettings: @MainActor () -> Void = {}

    public init() {}

    public func start() throws {
        guard engine == nil else { return }
        let engine = try BackupsEngine()
        engine.onChange = { [weak self] in self?.onChange() }
        engine.onAlert = { [notifier] in await notifier.tell($0) }
        self.engine = engine
        engine.start()
        askForNotifications()
    }

    public func stop() {
        engine?.stop()
        engine = nil
    }

    public func connectSettings(open: @escaping @MainActor () -> Void) {
        openSettings = open
    }

    public func makeSettingsViewController() -> NSViewController? {
        engine.map { SettingsControllers.hosting(BackupsSettingsView(engine: $0)) }
    }

    public func menuItems() -> [NSMenuItem] {
        guard let engine else { return [] }
        var items = engine.local.findings.map { finding in
            finding.id == "audit" && !engine.excludes.gaps.isEmpty
                ? ActionItem.wrapped(finding.line + "…", handler: openSettings) : ActionItem.wrappedNote(finding.line)
        }
        if !engine.excludes.copies.isEmpty {
            items.append(ActionItem("• Old copies: \(engine.excludes.copies.count) to delete…", handler: openSettings))
        }
        items += serverItems(engine.servers)
        if items.isEmpty {
            items = [engine.isChecking ? ActionItem.note("Checking…") : ActionItem("Set Up Backups…", handler: openSettings)]
        }
        if engine.alertsBlocked { items.append(ActionItem("⚠︎ Allow Notifications…") { [weak self] in self?.askForNotifications(again: true) }) }
        items.append(.separator())
        if engine.local.needsDiskAccess { items.append(ActionItem("Allow Full Disk Access…") { Self.openDiskAccess() }) }
        if !engine.config.sync.job.isEmpty, engine.local.sync?.isRunning != true {
            items.append(ActionItem("Back Up Now") { [weak self] in self?.backUp() })
        }
        items.append(ActionItem("Check Now") { engine.checkNow() })
        if !engine.config.sync.log.isEmpty {
            items.append(ActionItem("Open Sync Log") { Self.open(engine.config.sync.log) })
        }
        if let report = engine.local.auditReport {
            items.append(ActionItem("Open Excludes Report") { Self.open(report) })
        }
        return items
    }

    /// Healthy servers share a line, and their names show on hovering over it.
    private func serverItems(_ servers: [Finding]) -> [NSMenuItem] {
        let good = servers.filter { $0.level == .good }.map(\.name)
        let others = servers.filter { $0.level != .good }.map { ActionItem.wrappedNote($0.line) }
        guard !good.isEmpty else { return others }
        let rest = ActionItem.note(good.count == 1 ? "✓ \(good[0])" : "✓ \(good.count) \(others.isEmpty ? "" : "other ")servers")
        rest.toolTip = good.joined(separator: ", ")
        return others + [rest]
    }

    private func backUp() {
        Task { [weak self] in
            do { try await self?.engine?.backUpNow() } catch {
                NSApp.activate()
                NSAlert(error: error).runModal()
            }
        }
    }

    private static func openDiskAccess() {
        openSystemSettings("com.apple.preference.security?Privacy_AllFiles")
    }

    /// Then checks again, so that what could not be told is told now.
    private func askForNotifications(again: Bool = false) {
        Task { [weak self] in
            await NotificationAccess.ask(
                for: "Backups", reason: "Otherwise a failed backup only shows in Brol's menu.", again: again
            )
            self?.onChange()
            // The user may be in System Settings now, and macOS does not say when they are done.
            for _ in 0..<Self.settingsChecks where NotificationAccess.state != .allowed {
                guard self?.engine != nil else { return }
                try? await Task.sleep(for: .seconds(2))
                await NotificationAccess.refresh()
            }
            if NotificationAccess.state == .allowed { self?.engine?.tellAgain() }
        }
    }

    private static func openSystemSettings(_ pane: String) {
        guard let url = URL(string: "x-apple.systempreferences:\(pane)") else { return }
        NSWorkspace.shared.open(url)
    }

    private static func open(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path.expandingTilde))
    }
}
