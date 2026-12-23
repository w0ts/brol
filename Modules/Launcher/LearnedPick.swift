import CapsCanaveralCore
import Foundation

/// One remembered "typed this, opened that", as the settings list it.
struct LearnedPick: Equatable, Identifiable {
    let typed: String
    let appName: String

    var id: String { typed }

    static func list(_ memory: PickMemory, apps: [AppEntry]) -> [LearnedPick] {
        let names = Dictionary(apps.map { ($0.path, $0.name) }) { first, _ in first }
        return memory.picks
            .map { typed, path in
                let fileName = URL(fileURLWithPath: path).deletingPathExtension().lastPathComponent
                return LearnedPick(typed: typed, appName: names[path] ?? fileName)
            }
            .sorted { $0.typed < $1.typed }
    }
}

extension PickMemory {
    /// Without what was learned for exactly this text. Launch times stay: they only break ties.
    func removingPick(typed: String) -> PickMemory {
        PickMemory(picks: picks.filter { $0.key != typed }, lastLaunched: lastLaunched)
    }
}
