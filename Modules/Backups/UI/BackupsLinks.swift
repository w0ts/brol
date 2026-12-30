import AppKit

/// What the menu and the pane both open.
@MainActor
enum BackupsLinks {
    static func open(_ path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path.expandingTilde))
    }

    static func openDiskAccess() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") else { return }
        NSWorkspace.shared.open(url)
    }
}
