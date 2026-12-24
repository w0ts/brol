import AppKit
import os

/// Brol opened from the disk image, Downloads or anywhere else offers to install itself. Nothing has to be dragged:
/// a drag over an older Brol makes macOS delete the user's widgets (WidgetKeeper).
@MainActor
public enum AppInstaller {
    enum Plan: Equatable {
        case none                                     // it runs from where it belongs
        case install(target: URL, replacing: String?) // the version there now
        case openInstalled(URL, version: String)      // a newer one is there
    }

    nonisolated private static let log = Logger(subsystem: "brol", category: "install")
    private static let quitTime: Duration = .seconds(15)

    /// True for a Brol in an Applications folder: only that one looks after its widgets.
    public static var isInstalled: Bool {
        plan(for: Bundle.main.bundleURL, version: UpdateCheck.currentVersion, folders: folders) == .none
            && folders.contains { isInside(Bundle.main.bundleURL, $0) }
    }

    private static var folders: [URL] {
        [URL(fileURLWithPath: "/Applications"),
         FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications")]
    }

    private static func isInside(_ app: URL, _ folder: URL) -> Bool {
        app.resolvingSymlinksInPath().path.hasPrefix(folder.resolvingSymlinksInPath().path + "/")
    }

    /// `folders`: where apps belong, the preferred one first.
    static func plan(for app: URL, version: String, folders: [URL]) -> Plan {
        // Xcode's build folder: a developer runs it from there on purpose.
        if app.path.contains("/Build/Products/") { return .none }
        let places = folders.map { $0.appendingPathComponent("Brol.app", isDirectory: true) }
        let current = places.first { FileManager.default.fileExists(atPath: $0.path) }
        if folders.contains(where: { isInside(app, $0) }) {
            // "Brol 2.app" next to Brol.app is what Finder makes of "Keep Both".
            guard let current, current.resolvingSymlinksInPath() != app.resolvingSymlinksInPath(),
                  !places.contains(where: { $0.resolvingSymlinksInPath() == app.resolvingSymlinksInPath() }) else {
                return .none
            }
        }
        guard let current else {
            // Someone who does not administer this Mac cannot write to /Applications.
            let writable = zip(folders, places).first { FileManager.default.isWritableFile(atPath: $0.0.path) }?.1
            return .install(target: writable ?? places[places.count - 1], replacing: nil)
        }
        let info = NSDictionary(contentsOf: current.appendingPathComponent("Contents/Info.plist"))
        let installed = info?["CFBundleShortVersionString"] as? String ?? ""
        return UpdateCheck.isNewer(installed, than: version)
            ? .openInstalled(current, version: installed) : .install(target: current, replacing: installed)
    }

    /// Call first at launch. True: Brol is not to start from here, and quits when this is done.
    public static func takesOver() -> Bool {
        let version = UpdateCheck.currentVersion
        switch plan(for: Bundle.main.bundleURL, version: version, folders: folders) {
        case .none:
            return false
        case .openInstalled(let app, let installed):
            ask("A newer Brol is already installed", "This is \(version), you have \(installed). Yours opens now.", ["OK"])
            open(app)
        case .install(let target, let replacing):
            let place = target.deletingLastPathComponent() == folders[0] ? "Applications" : "your own Applications folder"
            let text = replacing.map { "It replaces Brol \($0). Your settings and widgets stay." }
                ?? "It goes into \(place), and its icon appears in the menu bar."
            guard ask("Install Brol \(version)?", text, ["Install", "Quit"]) else {
                NSApp.terminate(nil)
                return true
            }
            Task { await install(at: target) }
        }
        return true
    }

    private static func install(at target: URL) async {
        do {
            try await quitOthers()
            try SelfUpdate.installRunningApp(at: target)
        } catch {
            log.error("install failed: \(error.localizedDescription, privacy: .public)")
            ask("Could not install Brol", error.localizedDescription, ["OK"])
        }
        NSApp.terminate(nil)
    }

    private static func quitOthers() async throws {
        let id = Bundle.main.bundleIdentifier ?? ""
        let others = { NSRunningApplication.runningApplications(withBundleIdentifier: id)
            .filter { $0.processIdentifier != getpid() && !$0.isTerminated } }
        others().forEach { $0.terminate() }
        let end = ContinuousClock.now + quitTime
        while !others().isEmpty {
            guard ContinuousClock.now < end else {
                throw SelfUpdate.Failure("The Brol in the menu bar did not quit. Quit it there, then open this one again.")
            }
            try await Task.sleep(for: .milliseconds(200))
        }
    }

    private static func open(_ app: URL) {
        let options = NSWorkspace.OpenConfiguration()
        options.createsNewApplicationInstance = false
        NSWorkspace.shared.openApplication(at: app, configuration: options) { _, error in
            if let error { log.error("could not open \(app.path, privacy: .public): \(error.localizedDescription, privacy: .public)") }
            Task { @MainActor in NSApp.terminate(nil) }
        }
    }

    @discardableResult
    private static func ask(_ title: String, _ text: String, _ buttons: [String]) -> Bool {
        let alert = NSAlert()
        alert.messageText = title
        alert.informativeText = text
        buttons.forEach { alert.addButton(withTitle: $0) }
        NSApp.activate()
        return alert.runModal() == .alertFirstButtonReturn
    }
}
