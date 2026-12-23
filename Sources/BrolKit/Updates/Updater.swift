import AppKit
import os

/// Checks for a newer Brol at launch and every few hours. The shell shows "Update to Brol …" in the menu when there is
/// one; picking it installs in place (SelfUpdate) and relaunches. When that cannot be done, the release page opens.
@MainActor
public final class Updater {
    private static let interval: TimeInterval = 6 * 3600

    private let log = Logger(subsystem: "brol", category: "update")
    private var timer: Timer?
    private var installing = false
    private var available: UpdateCheck.Release?

    public init() {}

    public var isEnabled: Bool { UpdateCheck.isEnabled }

    public func start() {
        check()
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
    }

    public func toggle() {
        UserDefaults.standard.set(!isEnabled, forKey: UpdateCheck.settingKey)
        check()
    }

    private func check() {
        guard isEnabled else {
            available = nil
            return
        }
        Task {
            // No answer: an update found earlier stays on offer.
            guard let latest = await UpdateCheck.fetchLatest() else { return }
            // It may have been switched off while GitHub was answering.
            let isNewer = UpdateCheck.isNewer(latest.version, than: UpdateCheck.currentVersion)
            available = isEnabled && isNewer ? latest : nil
        }
    }

    /// "Update to Brol 0.2.0" for the top of the menu, only when there is a newer version.
    public func menuItem(onFailure: @escaping @MainActor (String) -> Void) -> NSMenuItem? {
        guard let release = available else { return nil }
        if installing { return ActionItem.note("Updating to Brol \(release.version)…") }
        let item = ActionItem("Update to Brol \(release.version)") { [weak self] in
            self?.install(release, onFailure: onFailure)
        }
        item.image = NSImage(systemSymbolName: "arrow.down.circle", accessibilityDescription: "Update")
        return item
    }

    /// Installs and quits; the hand-over script opens the new version.
    private func install(_ release: UpdateCheck.Release, onFailure: @escaping @MainActor (String) -> Void) {
        guard !installing else { return }
        guard let zip = release.zip else {
            NSWorkspace.shared.open(release.page)
            return
        }
        installing = true
        Task {
            do {
                try await SelfUpdate.install(zip)
                NSApp.terminate(nil)
            } catch {
                installing = false
                log.error("update failed: \(error.localizedDescription, privacy: .public)")
                onFailure(error.localizedDescription)
                NSWorkspace.shared.open(release.page)
            }
        }
    }
}
