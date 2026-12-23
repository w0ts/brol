import Defaults
import KeyboardShortcuts
import SwiftUI

/// Stands in for Maccy's AppDelegate, which is not compiled: the same name and the members Maccy's other sources
/// use. No status item, updater or login item; no data migrations (the installed app owns those).
class AppDelegate {
    nonisolated static let isTesting = false

    var showSettings: () -> Void = {}

    /// Created once and kept: an NSPanel released after `close()` is over-released.
    private(set) lazy var panel = FloatingPanel(
        contentRect: NSRect(origin: .zero, size: Defaults[.windowSize]),
        identifier: Bundle.main.bundleIdentifier ?? MaccyLocation.bundleIdentifier,
        onClose: { AppState.shared.popup.reset() }
    ) {
        ContentView()
    }
}
