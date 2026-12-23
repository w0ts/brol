import Foundation

/// Why the module cannot start right now.
enum StartProblem: LocalizedError, Equatable {
    case standaloneRunning
    case noAccessibility

    var errorDescription: String? {
        switch self {
        case .standaloneRunning: "quit Rectangle first"
        case .noAccessibility: "allow Brol to control the Mac (see Preferences)"
        }
    }

    static func current(standaloneRunning: Bool, trusted: Bool) -> StartProblem? {
        if standaloneRunning { return .standaloneRunning }
        return trusted ? nil : .noAccessibility
    }
}
