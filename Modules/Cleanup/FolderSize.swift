import Darwin
import Foundation

/// The space a folder takes, and when a file in it last changed.
struct FolderSize: Equatable, Sendable {
    var bytes: Int64 = 0
    var changed: Date?
    /// The git repositories and worktrees in it that are not a package manager's own copies.
    var repositories: [String] = []

    private static let gitName = ".git"
    /// Where SwiftPM and Xcode keep their clones of packages.
    private static let packageClones = ["/checkouts/", "/repositories/", "/SourcePackages/", "/_deps/"]

    /// Stays on the folder's disk and does not follow links.
    static func measure(_ paths: [String]) throws -> FolderSize {
        var size = FolderSize()
        var linked: Set<UInt64> = []
        var newest = 0
        var arguments: [UnsafeMutablePointer<CChar>?] = paths.map { strdup($0) } + [nil]
        defer { arguments.forEach { free($0) } }
        guard let walk = fts_open(&arguments, FTS_PHYSICAL | FTS_XDEV | FTS_NOCHDIR, nil) else {
            throw CocoaError(.fileReadUnknown)
        }
        defer { fts_close(walk) }
        var count = 0
        while let entry = fts_read(walk) {
            count += 1
            if count % 4096 == 0 { try Task.checkCancellation() }
            let info = Int32(entry.pointee.fts_info)
            if info == FTS_DP || info == FTS_NS || info == FTS_ERR || info == FTS_DNR { continue }
            if entry.pointee.fts_level > 0, Int(entry.pointee.fts_namelen) == gitName.count {
                let path = String(cString: entry.pointee.fts_path)
                // Only the part below the measured folder counts: that one may itself be in a "repositories".
                let below = paths.first { path.hasPrefix($0 + "/") }.map { String(path.dropFirst($0.count)) } ?? path
                if path.hasSuffix("/" + gitName), !packageClones.contains(where: below.contains) {
                    size.repositories.append(String(path.dropLast(gitName.count + 1)))
                }
            }
            guard let status = entry.pointee.fts_statp?.pointee else { continue }
            // Cargo links the same file into several folders.
            if status.st_nlink > 1, info != FTS_D, !linked.insert(status.st_ino).inserted { continue }
            size.bytes += Int64(status.st_blocks) * 512
            if info == FTS_F { newest = max(newest, status.st_mtimespec.tv_sec) }
        }
        size.changed = newest > 0 ? Date(timeIntervalSince1970: TimeInterval(newest)) : nil
        return size
    }
}
