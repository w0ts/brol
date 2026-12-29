/// How macOS looks. Auto is light by day and dark by night.
enum AppearanceMode: String, CaseIterable, Sendable {
    case light = "Light", dark = "Dark", auto = "Auto"

    init(isDark: Bool, isAutomatic: Bool) {
        self = isAutomatic ? .auto : isDark ? .dark : .light
    }

    /// What the shortcut goes to.
    var next: AppearanceMode {
        switch self {
        case .light: .dark
        case .dark: .auto
        case .auto: .light
        }
    }

    var symbol: String {
        switch self {
        case .light: "sun.max.fill"
        case .dark: "moon.fill"
        case .auto: "circle.lefthalf.filled"
        }
    }
}
