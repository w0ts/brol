import Foundation
import Observation

/// The open gaps, and what the user does about them.
@MainActor
@Observable
final class ExcludesModel {
    private static let copiesKey = "backups.oldCopies"

    private(set) var gaps: [ExcludeGap] = []
    private(set) var copies: [OldCopies]
    private(set) var isBusy = false
    private(set) var problems: [String] = []

    @ObservationIgnored var settingsFile = ""
    @ObservationIgnored var onFixed: () -> Void = {}
    @ObservationIgnored private let defaults: UserDefaults

    init(defaults: UserDefaults) {
        self.defaults = defaults
        copies = []
        guard let stored = defaults.data(forKey: Self.copiesKey) else { return }
        do { copies = try JSONDecoder().decode([OldCopies].self, from: stored) } catch {
            // The only record of what is left elsewhere: put aside, not overwritten.
            defaults.set(stored, forKey: Self.copiesKey + ".unreadable")
            problems = ["The list of old copies could not be read: \(error.localizedDescription)"]
        }
    }

    func show(_ found: [ExcludeGap]) {
        if !isBusy, found != gaps { gaps = found }
    }

    func keep(_ gap: ExcludeGap) {
        change { fixer in
            try fixer.keep(gap)
            return []
        }
    }

    func exclude(_ gap: ExcludeGap) {
        change { [weak self] fixer in
            await fixer.exclude(gap) { self?.remember($0) }
        }
    }

    func delete(_ old: OldCopies) {
        change { [weak self] fixer in
            let result = try await fixer.delete(old)
            self?.replace(old, with: result.left)
            return result.problems
        }
    }

    /// Leaves the copies where they are and stops mentioning them.
    func forget(_ old: OldCopies) {
        replace(old, with: nil)
        onFixed()
    }

    /// One change at a time, then the gaps are read again from the files that were changed.
    private func change(_ work: @escaping @MainActor (ExcludeFixer) async throws -> [String]) {
        guard !isBusy else { return }
        isBusy = true
        problems = []
        Task {
            do {
                let fixer = try ExcludeFixer(settingsFile: settingsFile)
                problems += try await work(fixer)
                gaps = try await fixer.openGaps()
            } catch { problems.append(error.localizedDescription) }
            isBusy = false
            onFixed()
        }
    }

    private func remember(_ new: OldCopies) {
        store(copies.filter { $0.id != new.id } + [new])
    }

    private func replace(_ old: OldCopies, with next: OldCopies?) {
        store(copies.compactMap { $0.id == old.id ? next : $0 })
    }

    private func store(_ next: [OldCopies]) {
        copies = next
        do { defaults.set(try JSONEncoder().encode(next), forKey: Self.copiesKey) } catch {
            problems.append(error.localizedDescription)
        }
    }
}
