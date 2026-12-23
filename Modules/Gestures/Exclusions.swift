import Foundation

/// An app, a window title, or both, where the right button is left alone.
struct ExclusionRule: Codable, Equatable, Sendable, Identifiable {
    let id: UUID
    let appPath: String
    let titleContains: String
    let isEnabled: Bool

    init(id: UUID = UUID(), appPath: String = "", titleContains: String = "", isEnabled: Bool = true) {
        self.id = id
        self.appPath = appPath
        self.titleContains = titleContains
        self.isEnabled = isEnabled
    }

    func with(appPath: String? = nil, titleContains: String? = nil, isEnabled: Bool? = nil) -> ExclusionRule {
        ExclusionRule(
            id: id, appPath: appPath ?? self.appPath, titleContains: titleContains ?? self.titleContains,
            isEnabled: isEnabled ?? self.isEnabled
        )
    }
}

/// The title of the window under the pointer.
enum WindowTitle: Equatable, Sendable {
    case title(String)
    case none
    /// The app did not answer in time.
    case timedOut
}

struct Exclusions: Sendable {
    let rules: [ExclusionRule]

    var isEmpty: Bool { !rules.contains { $0.isEnabled } }

    /// `title` is asked for at most once, and only when a rule needs it.
    func excludes(appPath: String?, title: () -> WindowTitle) -> Bool {
        let app = appPath.map(Self.normalized) ?? ""
        let forThisApp = rules.filter { rule in
            let wanted = Self.normalized(rule.appPath)
            let needsTitle = !rule.titleContains.isEmpty
            return rule.isEnabled && (wanted.isEmpty ? needsTitle : wanted == app)
        }
        if forThisApp.contains(where: { $0.titleContains.isEmpty }) { return true }
        guard !forThisApp.isEmpty else { return false }
        switch title() {
        case .none: return false
        // Better a missed gesture than a swallowed click in a window that should be left alone.
        case .timedOut: return true
        case .title(let text): return forThisApp.contains { text.localizedCaseInsensitiveContains($0.titleContains) }
        }
    }

    private static func normalized(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "" : URL(fileURLWithPath: trimmed).standardizedFileURL.path
    }
}

/// A window on screen, in the coordinates of mouse events.
struct ScreenWindow: Equatable, Sendable {
    /// Layers from here up belong to the system (the Dock keeps a screen-sized window at 20).
    static let systemLayer = 20

    let pid: Int32
    let layer: Int
    let alpha: Double
    let x: Double
    let y: Double
    let width: Double
    let height: Double

    /// The owner of the frontmost ordinary window under `point`; `windows` run from front to back.
    static func owner(at point: GesturePoint, in windows: [ScreenWindow], ignoring pid: Int32) -> Int32? {
        windows.first { window in
            window.pid != pid && window.alpha > 0 && window.layer >= 0 && window.layer < systemLayer
                && point.x >= window.x && point.x < window.x + window.width
                && point.y >= window.y && point.y < window.y + window.height
        }?.pid
    }
}
