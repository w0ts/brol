import Foundation

enum ExcludeError: LocalizedError, Equatable {
    case unsafePath(String)
    case missingFile(String)
    case toolFailed(String)
    case notIgnored
    case hasExceptions
    case syncthing(String)

    var errorDescription: String? {
        switch self {
        case .unsafePath(let path): "This path cannot be written as a rule: \(path)"
        case .missingFile(let path): "\(path) is missing. Nothing was changed there."
        case .toolFailed(let what): what
        case .notIgnored: "Syncthing on this Mac does not ignore the path yet, so nothing was deleted. Try again in a minute."
        case .hasExceptions: "Its Syncthing folder has ignore rules with exceptions (“!”), so this one has to be done by hand."
        case .syncthing(let why): "Syncthing: \(why)"
        }
    }
}

/// The exact lines and commands. Rules are anchored, so that they never match another folder of the same name.
enum ExcludeRules {
    static func rclone(_ gap: ExcludeGap) throws -> String {
        "/" + escaped(try checked(gap.relative)) + (gap.isFolder ? "/**" : "")
    }

    /// Syncthing compares composed names, whatever way macOS stored an accent.
    static func syncthing(_ folder: ExcludeGap.Folder) throws -> String {
        "/" + escaped(try checked(folder.relative)).precomposedStringWithCanonicalMapping
    }

    /// Kept in the backups on purpose, by every tool.
    static func allowed(_ gap: ExcludeGap) throws -> String {
        gap.relative.isEmpty ? "/" + (try checked(String(gap.path.dropFirst()))) : try checked(gap.relative)
    }

    /// Adds the rule to a replica's own ignore file, unless it is there.
    static func remoteIgnore(_ rule: String, in replica: AuditSettings.Replica) throws -> String {
        let file = quoted(try root(of: replica) + "/.stignore")
        let line = quoted(rule)
        return "touch \(file) && { grep -qxF -e \(line) \(file) || "
            + "{ [ -z \"$(tail -c1 \(file))\" ] || echo >> \(file); printf '%s\\n' \(line) >> \(file); }; }"
    }

    /// `rm -rf` is content with a path that is not there, so that is looked at before and after. And only in a folder
    /// that never sends its changes on: elsewhere the deletion would travel to the other machines.
    static func remoteDelete(_ relative: String, in replica: AuditSettings.Replica) throws -> String {
        let place = quoted(try target(relative, in: replica))
        let folder = quoted("path=\"\(try root(of: replica))\"")
        return """
        here=$(cat ~/.local/state/syncthing/config.xml ~/.config/syncthing/config.xml 2>/dev/null | grep '<folder ' | grep -F -e \(folder))
        [ -n "$here" ] || exit \(Refusal.notReceiveOnly.rawValue)
        printf '%s\\n' "$here" | grep -qvF 'type="receiveonly"' && exit \(Refusal.notReceiveOnly.rawValue)
        [ -e \(place) ] || exit \(Refusal.notFound.rawValue)
        rm -rf -- \(place)
        [ ! -e \(place) ] || exit \(Refusal.notGone.rawValue)
        """
    }

    enum Refusal: Int32 {
        case notReceiveOnly = 71
        case notFound = 72
        case notGone = 73

        var reason: String {
            switch self {
            case .notReceiveOnly: "its Syncthing folder is not “receive only”, so nothing was deleted"
            case .notFound: "the folder is not there; nothing was deleted"
            case .notGone: "the folder could not be deleted completely"
            }
        }
    }

    /// In plain ASCII: `Process` changes how accents are written in its arguments, and then nothing matches.
    static func transportable(_ script: String) -> String {
        "echo \(Data(script.utf8).base64EncodedString()) | base64 -d | sh"
    }

    static func target(_ relative: String, in replica: AuditSettings.Replica) throws -> String {
        try root(of: replica) + "/" + checked(relative).precomposedStringWithCanonicalMapping
    }

    /// A replica's folder is never near the top of the disk.
    private static func root(of replica: AuditSettings.Replica) throws -> String {
        guard replica.path.hasPrefix("/") else { throw ExcludeError.unsafePath(replica.path) }
        let path = try checked(String(replica.path.dropFirst()))
        guard path.split(separator: "/").count >= 3 else { throw ExcludeError.unsafePath(replica.path) }
        return "/" + path
    }

    /// A plain relative path: nothing that leaves its folder, names the folder itself or breaks a line.
    private static func checked(_ path: String) throws -> String {
        let parts = path.split(separator: "/", omittingEmptySubsequences: false)
        let isPlain = !path.isEmpty && parts.allSatisfy { !$0.isEmpty && $0 != "." && $0 != ".." }
        let breaksLines = path.unicodeScalars.contains { CharacterSet.controlCharacters.union(.newlines).contains($0) }
        guard isPlain, !breaksLines, path == path.trimmingCharacters(in: .whitespaces) else {
            throw ExcludeError.unsafePath(path)
        }
        return path
    }

    private static func escaped(_ path: String) -> String {
        path.replacing(/[\\*?\[\]{}]/) { "\\" + $0.output }
    }

    private static func quoted(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }
}

/// A list of rules, one per line, that people edit too: only ever added to, after a copy was saved.
struct RuleFile {
    /// The file itself, not a link to it: a copy of a link would not keep the old text.
    let path: String

    init(path: String) {
        self.path = URL(fileURLWithPath: path).resolvingSymlinksInPath().path
    }

    /// Byte for byte: to Swift two ways of writing an accent are equal, to the backup tools they are not.
    func contains(_ rule: String) -> Bool {
        guard let data = FileManager.default.contents(atPath: path) else { return false }
        return data.split(separator: UInt8(ascii: "\n")).contains { line in
            (line.last == UInt8(ascii: "\r") ? line.dropLast() : line).elementsEqual(rule.utf8)
        }
    }

    func add(_ rule: String, creating: Bool, now: Date = Date()) throws {
        guard !contains(rule) else { return }
        let files = FileManager.default
        let url = URL(fileURLWithPath: path)
        if !files.fileExists(atPath: path) {
            guard creating else { throw ExcludeError.missingFile(path) }
            return try Data((rule + "\n").utf8).write(to: url, options: .withoutOverwriting)
        }
        let copy = "\(path).bak-\(Self.stamp(now))"
        if !files.fileExists(atPath: copy) { try files.copyItem(atPath: path, toPath: copy) }
        let isOpenEnded = try Data(contentsOf: url).last.map { $0 != UInt8(ascii: "\n") } ?? false
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        try file.seekToEnd()
        try file.write(contentsOf: Data(((isOpenEnded ? "\n" : "") + rule + "\n").utf8))
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}
