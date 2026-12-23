import Foundation

/// Where the history and the preferences live. An installed Maccy's files are used in place, not copied.
nonisolated struct MaccyLocation: Equatable, Sendable {
    static let bundleIdentifier = "org.p0deje.Maccy"

    /// A full path, which makes `UserDefaults(suiteName:)` use that very plist.
    let preferencesSuiteName: String
    let store: URL
    /// Maccy's sandbox container when its files are used, nil when Brol has its own.
    let sharedDirectory: URL?

    var preferencesFile: URL { URL(filePath: preferencesSuiteName + ".plist") }

    static func resolve(home: URL, brolSupport: URL, exists: (URL) -> Bool) -> MaccyLocation {
        let container = home.appending(path: "Library/Containers/\(bundleIdentifier)")
        guard exists(container) else {
            let own = brolSupport.appending(path: "Clipboard")
            return MaccyLocation(
                preferencesSuiteName: own.appending(path: "preferences").path,
                store: own.appending(path: "Storage.sqlite"),
                sharedDirectory: nil
            )
        }
        let library = container.appending(path: "Data/Library")
        return MaccyLocation(
            preferencesSuiteName: library.appending(path: "Preferences/\(bundleIdentifier)").path,
            store: library.appending(path: "Application Support/Maccy/Storage.sqlite"),
            sharedDirectory: library
        )
    }

    /// Two programs must not watch the clipboard into the same store.
    static func isStandaloneRunning(in bundleIdentifiers: [String]) -> Bool {
        bundleIdentifiers.contains(bundleIdentifier)
    }
}
