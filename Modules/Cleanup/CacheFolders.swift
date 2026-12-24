import Foundation

/// The big folders in ~/Library/Caches.
enum CacheFolders {
    static let folder = NSHomeDirectory() + "/Library/Caches"
    private static let jetBrains = "JetBrains"
    /// The rest of a JetBrains folder is no cache: Local History, for one, is the only copy of undone work.
    private static let jetBrainsParts = ["caches", "index"]

    /// Apple's own without its usual prefix.
    private static let apple: Set<String> = ["CloudKit", "GeoServices", "PassKit", "GameKit", "FamilyCircle", "Animoji", "familycircled"]

    static func find(in folder: String = folder) -> [CleanupItem] {
        let manager = FileManager.default
        func folders(_ path: String) -> [String] {
            ((try? manager.contentsOfDirectory(atPath: path)) ?? []).filter { name in
                (try? manager.attributesOfItem(atPath: "\(path)/\(name)")[.type] as? FileAttributeType) == .typeDirectory
            }
        }
        // macOS looks after its own.
        let others = folders(folder).filter { $0 != jetBrains && !$0.hasPrefix("com.apple.") && !apple.contains($0) }
            .map { CleanupItem(kind: .cache, path: "\(folder)/\($0)") }
        let ides = folders("\(folder)/\(jetBrains)").compactMap { name -> CleanupItem? in
            let path = "\(folder)/\(jetBrains)/\(name)"
            let parts = jetBrainsParts.filter { manager.fileExists(atPath: "\(path)/\($0)") }
            guard !parts.isEmpty else { return nil }
            return CleanupItem(kind: .cache, path: path, parts: parts, note: "Local History stays")
        }
        return others + ides
    }

    struct App: Equatable, Sendable {
        let bundleID: String
        let name: String
    }

    /// The running app a cache seems to belong to.
    static func owner(of path: String, among apps: [App]) -> App? {
        let relative = path.hasPrefix(folder + "/") ? String(path.dropFirst(folder.count + 1)) : (path as NSString).lastPathComponent
        let key = String(relative.split(separator: "/").first ?? "").lowercased()
        guard key.count > 2 else { return nil }
        return apps.first { app in
            let id = app.bundleID.lowercased()
            return !id.isEmpty && (id.contains(key) || key.contains(id)) || app.name.lowercased() == key
        }
    }
}
