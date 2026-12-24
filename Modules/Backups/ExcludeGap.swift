import Foundation

/// A path that looks like junk and is still copied by at least one backup tool.
struct ExcludeGap: Equatable, Sendable, Identifiable {
    struct Folder: Codable, Equatable, Sendable {
        /// The Syncthing folder's label, where it is on this Mac, and the path inside it.
        let label: String
        let root: String
        let relative: String
    }

    let path: String
    /// Relative to the home folder; empty for something outside it.
    let relative: String
    let isFolder: Bool
    let bytes: Int64
    let reason: String
    var inRclone: Bool
    var inTimeMachine: Bool
    var folders: [Folder]

    var id: String { path }
    var isOpen: Bool { inRclone || inTimeMachine || !folders.isEmpty }
    var size: String { bytes.formatted(.byteCount(style: .file)) }

    var tools: [String] {
        (inRclone ? ["rclone"] : []) + (inTimeMachine ? ["Time Machine"] : []) + (folders.isEmpty ? [] : ["Syncthing"])
    }

    /// "1 path (Syncthing)", or with more than one: "3 paths (rclone 1, Syncthing 2)".
    static func summary(_ gaps: [ExcludeGap]) -> String {
        guard let first = gaps.first else { return "nothing to exclude" }
        guard gaps.count > 1 else { return "1 path (\(first.tools.joined(separator: ", ")))" }
        let counts = ["rclone", "Time Machine", "Syncthing"].compactMap { tool in
            let count = gaps.count { $0.tools.contains(tool) }
            return count > 0 ? "\(tool) \(count)" : nil
        }
        return "\(gaps.count) paths (\(counts.joined(separator: ", ")))"
    }
}

/// `latest.json` of the audit.
struct AuditResult: Decodable {
    private struct Item: Decodable {
        struct Verdicts: Decodable {
            struct Gaps: Decodable {
                var rclone: Bool?
                var tm: Bool?
                var syncthing: [String: String]?
            }

            var gaps: Gaps?
            var syncthing_paths: [String: String]?
        }

        let abs_path: String
        let rel_path: String
        let is_dir: Bool
        let bytes: Int64
        let reason: String
        let verdicts: Verdicts

        var gap: ExcludeGap {
            let roots = verdicts.syncthing_paths ?? [:]
            let folders = (verdicts.gaps?.syncthing ?? [:]).sorted { $0.key < $1.key }.compactMap { label, relative in
                roots[label].map { ExcludeGap.Folder(label: label, root: $0, relative: relative) }
            }
            return ExcludeGap(
                path: abs_path, relative: rel_path, isFolder: is_dir, bytes: bytes, reason: reason,
                inRclone: verdicts.gaps?.rclone ?? false, inTimeMachine: verdicts.gaps?.tm ?? false, folders: folders
            )
        }
    }

    let gaps: [ExcludeGap]

    /// Only what the audit calls junk. Its "large trees" are probably real data and are left out on purpose.
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        gaps = try box.decode([Item].self, forKey: .findings).map(\.gap)
    }

    private enum CodingKeys: String, CodingKey { case findings }
}

/// The audit's own settings, so that both work on the same files.
struct AuditSettings: Decodable, Equatable, Sendable {
    struct Replica: Codable, Equatable, Sendable {
        let ssh: String
        var device: String?
        let path: String

        var name: String { device ?? ssh }
    }

    private struct OneOrMore: Decodable {
        let all: [Replica]

        init(from decoder: any Decoder) throws {
            all = try (try? [Replica](from: decoder)) ?? [Replica(from: decoder)]
        }
    }

    let rcloneExcludes: String
    let allowlist: String
    let outputFolder: String
    let syncthingConfig: String
    /// Copies of a Syncthing folder on other machines, by folder id.
    let replicas: [String: [Replica]]

    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        rcloneExcludes = try box.decode(String.self, forKey: .rclone_exclude_file).expandingTilde
        allowlist = try box.decode(String.self, forKey: .allowlist).expandingTilde
        outputFolder = try box.decode(String.self, forKey: .output_dir).expandingTilde
        syncthingConfig = try box.decode(String.self, forKey: .syncthing_config).expandingTilde
        replicas = try (box.decodeIfPresent([String: OneOrMore].self, forKey: .syncthing_remotes) ?? [:])
            .mapValues(\.all)
    }

    private enum CodingKeys: String, CodingKey {
        case rclone_exclude_file, allowlist, output_dir, syncthing_config, syncthing_remotes
    }
}
