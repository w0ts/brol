import AppKit
import BrolKit
import os
import UserNotifications

/// Lists what can be deleted when the disk fills up. Nothing goes without the user picking it.
public final class CleanupModule: BrolModule {
    public let id = "Cleanup"
    public let title = "Cleanup"
    public let permissions: [ModulePermission] = [.notifications]
    public var onChange: () -> Void = {}
    public let symbol = "trash"
    public let summary = "What fills the disk and can go: build folders, caches, merged worktrees and Time Machine's snapshots."

    private var model: CleanupModel?
    private var openSettings: @MainActor () -> Void = {}

    public init() {}

    public func start() throws {
        guard model == nil else { return }
        let model = CleanupModel()
        model.onChange = { [weak self] in self?.onChange() }
        model.onLow = { await Self.tell($0, $1) }
        self.model = model
        model.start()
        Task { await NotificationAccess.ask(for: title, reason: "Otherwise a full disk only shows in Brol's menu.") }
    }

    public func stop() {
        model?.stop()
        model = nil
    }

    public func connectSettings(open: @escaping @MainActor () -> Void) {
        openSettings = open
    }

    public func makeSettingsViewController() -> NSViewController? {
        model.map { SettingsControllers.hosting(CleanupView(model: $0)) }
    }

    public func menuItems() -> [NSMenuItem] {
        guard let model else { return [] }
        let space = model.space.map { ActionItem.note(($0.isLow ? "⚠︎ " : "✓ ") + $0.line) }
        return [space].compactMap { $0 } + [ActionItem("Clean Up…", handler: openSettings)]
    }

    private static func tell(_ space: DiskSpace.State, _ items: [CleanupItem]) async -> Bool {
        guard await NotificationAccess.refresh() == .allowed else { return false }
        let content = UNMutableNotificationContent()
        content.title = "Cleanup: \(space.line)"
        content.body = items.advice
        content.sound = .default
        do {
            try await UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: "cleanup.low", content: content, trigger: nil))
            return true
        } catch {
            Logger(subsystem: "io.github.w0ts.brol", category: "Cleanup").error("notification: \(error.localizedDescription)")
            return false
        }
    }
}

extension DiskSpace.State {
    var line: String { "\(free.formatted(.byteCount(style: .file))) free (\(Int(percent)) %)" }
}

extension [CleanupItem] {
    /// One line on what a cleanup could bring.
    var advice: String {
        let ready = filter { $0.blocked == nil }
        let size = ready.freedBytes
        let hasSnapshot = ready.contains { $0.kind == .snapshot }
        let folders = size > 0 ? "Up to \(size.formatted(.byteCount(style: .file))) can go" : nil
        let parts = [folders, hasSnapshot ? "a Time Machine snapshot holds on to deleted files" : nil].compactMap { $0 }
        let text = parts.isEmpty ? "Brol found nothing it could clean" : parts.joined(separator: ", and ") + ". See Brol, Clean Up"
        return text.prefix(1).uppercased() + text.dropFirst() + "."
    }
}
