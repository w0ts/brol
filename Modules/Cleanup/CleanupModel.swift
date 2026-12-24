import AppKit
import Observation
import os

private let log = Logger(subsystem: "io.github.w0ts.brol", category: "Cleanup")

/// Watches the free space, and holds the list the user picks from.
@MainActor
@Observable
final class CleanupModel {
    private static let period = Duration.seconds(5 * 60)
    private static let toldKey = "cleanup.told"
    private static let foldersKey = "cleanup.folders"
    private static let usualFolders = ["GitHub", "Developer", "Projects", "Code", "src"]
    private static let staysFresh: TimeInterval = 10 * 60

    enum Work: Equatable { case scanning, deleting }

    private(set) var space: DiskSpace.State?
    private(set) var items: [CleanupItem] = []
    private(set) var picked: Set<String> = []
    private(set) var work: Work?
    private(set) var scanned: Date?
    private(set) var problems: [String] = []
    private(set) var outcome: String?
    private(set) var folders: [String]

    @ObservationIgnored var onChange: () -> Void = {}
    /// Shows a notification; false when macOS did not.
    @ObservationIgnored var onLow: (DiskSpace.State, [CleanupItem]) async -> Bool = { _, _ in false }
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var watch: Task<Void, Never>?
    @ObservationIgnored private var scanTask: Task<Void, Never>?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        folders = defaults.stringArray(forKey: Self.foldersKey) ?? Self.usualFolders
            .map { "\(NSHomeDirectory())/\($0)" }.filter { FileManager.default.fileExists(atPath: $0) }
    }

    var pickedItems: [CleanupItem] { items.filter { picked.contains($0.id) && $0.blocked == nil } }

    func start() {
        watch = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await look()
                try? await Task.sleep(for: Self.period, clock: .continuous)
            }
        }
    }

    /// A deletion that runs is finished: half a folder is no use to anyone.
    func stop() {
        watch?.cancel()
        watch = nil
        scanTask?.cancel()
    }

    func scanIfOld() {
        if scanned.map({ Date().timeIntervalSince($0) > Self.staysFresh }) ?? true { scan() }
    }

    func scan() {
        guard work == nil else { return }
        outcome = nil
        problems = []
        startScan()
    }

    @discardableResult
    private func startScan() -> Task<Void, Never> {
        let task = Task { await runScan() }
        scanTask = task
        return task
    }

    func pick(_ item: CleanupItem, _ isPicked: Bool) {
        picked = isPicked ? picked.union([item.id]) : picked.subtracting([item.id])
    }

    /// Exactly the items the user confirmed, whatever the list says by now.
    func delete(_ chosen: [CleanupItem]) {
        guard work == nil, !chosen.isEmpty else { return }
        work = .deleting
        problems = []
        outcome = nil
        Task {
            let before = try? DiskSpace.current().free
            let cleaner = cleaner()
            let failed = await Task.detached(priority: .utility) { await cleaner.delete(chosen) }.value
            readSpace()
            work = nil
            await startScan().value
            problems = failed + problems
            // Measured, not added up: a snapshot can hold on to all of it.
            if let before, let after = space?.free {
                let freed = max(0, after - before)
                outcome = "\(freed.formatted(.byteCount(style: .file))) more free than before"
                    + (items.contains { $0.kind == .snapshot } ? ". A Time Machine snapshot may still hold on to the rest" : "")
            }
        }
    }

    func setFolders(_ next: [String]) {
        folders = next
        defaults.set(next, forKey: Self.foldersKey)
        scanned = nil
        items = []
        picked = []
        let running = scanTask
        running?.cancel()
        Task {
            await running?.value
            scan()
        }
    }

    private func cleaner() -> Cleaner {
        let apps = NSWorkspace.shared.runningApplications.map {
            CacheFolders.App(bundleID: $0.bundleIdentifier ?? "", name: $0.localizedName ?? "")
        }
        return Cleaner(roots: folders, apps: apps)
    }

    private func runScan() async {
        guard work == nil else { return }
        work = .scanning
        let cleaner = cleaner()
        let search = Task.detached(priority: .utility) { try await cleaner.scan() }
        do {
            let result = try await withTaskCancellationHandler { try await search.value } onCancel: { search.cancel() }
            items = result.items
            problems += result.problems
            picked = picked.intersection(items.map(\.id))
            scanned = Date()
        } catch is CancellationError {} catch { problems.append(error.localizedDescription) }
        work = nil
        onChange()
    }

    private func readSpace() {
        do { space = try DiskSpace.current() } catch { log.error("free space: \(error.localizedDescription)") }
    }

    private func look() async {
        readSpace()
        onChange()
        guard let space else { return }
        let step = DiskSpace.alert(space, told: defaults.object(forKey: Self.toldKey) as? Date, now: Date())
        guard step.tell else { return defaults.set(step.told, forKey: Self.toldKey) }
        // A list that is being made or worked on will be there the next time.
        guard work == nil else { return }
        await startScan().value
        guard !Task.isCancelled, scanned != nil else { return }
        if await onLow(space, items) { defaults.set(Date(), forKey: Self.toldKey) }
    }
}
