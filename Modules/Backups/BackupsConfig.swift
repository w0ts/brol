import Foundation

/// What to watch. It names private machines and paths, so it lives in a file on this Mac, never in the code.
struct BackupsConfig: Codable, Equatable, Sendable {
    struct Sync: Codable, Equatable, Sendable {
        var name = "Mac sync"
        /// The log the sync job writes; see `SyncLog` for the lines that are understood.
        var log = ""
        /// launchd label of the job that syncs, for "Back Up Now". Empty: no such button.
        var job = ""
        var maxAgeHours = 36
    }

    struct Server: Codable, Equatable, Sendable, Identifiable {
        var id = UUID()
        var name = ""
        /// A host as `ssh` takes it: an alias from ~/.ssh/config, or user@host.
        var host = ""
        /// A host to go through (`ssh -J`). Empty: direct.
        var jump = ""

        init(name: String = "", host: String = "", jump: String = "") {
            self.name = name
            self.host = host
            self.jump = jump
        }

        init(from decoder: any Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            self.init(
                name: try box.decode(String.self, forKey: .name), host: try box.decode(String.self, forKey: .host),
                jump: try box.decodeIfPresent(String.self, forKey: .jump) ?? ""
            )
        }

        func encode(to encoder: any Encoder) throws {
            var box = encoder.container(keyedBy: CodingKeys.self)
            try box.encode(name, forKey: .name)
            try box.encode(host, forKey: .host)
            if !jump.isEmpty { try box.encode(jump, forKey: .jump) }
        }

        private enum CodingKeys: String, CodingKey { case name, host, jump }

        static func == (left: Server, right: Server) -> Bool {
            (left.name, left.host, left.jump) == (right.name, right.host, right.jump)
        }
    }

    /// Where results also go: InfluxDB write addresses, and the series (name and tags) for each value.
    struct Metrics: Codable, Equatable, Sendable {
        var urls: [String] = []
        var ageSeries = ""
        var accessSeries = ""
    }

    var sync = Sync()
    var timeMachine = true
    /// Syncthing's config.xml on this Mac. Empty: not checked.
    var syncthing = ""
    var servers: [Server] = []
    /// Run on every server. Each line it prints is a problem, except those starting with ✓.
    var serverCommand = ""
    /// One-line summary written by an audit of the backup's excludes ("gaps=1 … report=/path").
    var auditSummary = ""
    /// The audit's own settings file; with it Brol can fix what the audit found.
    var auditSettings = ""
    var metrics = Metrics()

    init() {}

    /// A part missing from the file keeps its default.
    init(from decoder: any Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        let initial = BackupsConfig()
        sync = try box.decodeIfPresent(Sync.self, forKey: .sync) ?? initial.sync
        timeMachine = try box.decodeIfPresent(Bool.self, forKey: .timeMachine) ?? initial.timeMachine
        syncthing = try box.decodeIfPresent(String.self, forKey: .syncthing) ?? initial.syncthing
        servers = try box.decodeIfPresent([Server].self, forKey: .servers) ?? initial.servers
        serverCommand = try box.decodeIfPresent(String.self, forKey: .serverCommand) ?? initial.serverCommand
        auditSummary = try box.decodeIfPresent(String.self, forKey: .auditSummary) ?? initial.auditSummary
        auditSettings = try box.decodeIfPresent(String.self, forKey: .auditSettings) ?? initial.auditSettings
        metrics = try box.decodeIfPresent(Metrics.self, forKey: .metrics) ?? initial.metrics
    }

    static var file: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Brol/Backups.json")
    }

    /// No file yet is a fresh start; a file that cannot be read is an error, so that it is never overwritten.
    static func load(from file: URL) throws -> BackupsConfig {
        guard FileManager.default.fileExists(atPath: file.path) else { return BackupsConfig() }
        return try JSONDecoder().decode(BackupsConfig.self, from: Data(contentsOf: file))
    }

    func save(to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try FileManager.default.createDirectory(
            at: file.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try encoder.encode(self).write(to: file, options: .atomic)
    }
}

extension String {
    var expandingTilde: String { (self as NSString).expandingTildeInPath }
}
