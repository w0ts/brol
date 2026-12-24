import Foundation

/// Finds the folders that tools fill and can fill again, and the repositories around them.
enum BuildFolders {
    static let names: Set<String> = ["target", "build", ".build", "node_modules", ".venv"]
    private static let deepest = 9

    struct Found: Equatable {
        var builds: [String] = []
        var repositories: [String] = []
    }

    static func find(in roots: [String]) throws -> Found {
        try roots.reduce(into: Found()) { found, root in try look(in: root, depth: 0, &found) }
    }

    private static func look(in folder: String, depth: Int, _ found: inout Found) throws {
        try Task.checkCancellation()
        guard depth < deepest, let names = try? FileManager.default.contentsOfDirectory(atPath: folder) else { return }
        for name in names {
            let path = "\(folder)/\(name)"
            // Not through links: they may lead anywhere.
            guard (try? FileManager.default.attributesOfItem(atPath: path)[.type] as? FileAttributeType) == .typeDirectory
            else { continue }
            if name == ".git" {
                found.repositories.append(folder)
            } else if Self.names.contains(name) {
                found.builds.append(path)
            } else {
                try look(in: path, depth: depth + 1, &found)
            }
        }
    }

    /// Whether a tool's own mark shows what made it. "build" and "target" are also names people pick themselves.
    static func isRecognised(_ path: String) -> Bool {
        let parent = (path as NSString).deletingLastPathComponent
        let marks: [String] = switch (path as NSString).lastPathComponent {
        case "target": ["\(path)/CACHEDIR.TAG", "\(path)/.rustc_info.json"]
        case ".build": ["\(parent)/Package.swift"]
        case "node_modules": ["\(parent)/package.json"]
        case ".venv": ["\(path)/pyvenv.cfg"]
        default: []
        }
        return marks.contains { FileManager.default.fileExists(atPath: $0) }
    }
}
