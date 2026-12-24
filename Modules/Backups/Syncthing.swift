import Foundation

/// The Syncthing on this Mac, through its own local interface.
struct Syncthing: Sendable {
    private let address: String
    private let key: String
    /// Folder ids by path.
    private let ids: [String: [String]]
    /// Folders that should be working: a paused one was paused on purpose.
    private let active: [(id: String, name: String)]

    /// The key is only read when it is used, and goes nowhere else.
    init(config path: String) throws {
        let document = try XMLDocument(contentsOf: URL(fileURLWithPath: path.expandingTilde))
        func text(_ xpath: String) throws -> String? { try document.nodes(forXPath: xpath).first?.stringValue }
        guard let key = try text("/configuration/gui/apikey"), let address = try text("/configuration/gui/address"),
              let port = address.split(separator: ":").last.flatMap({ Int($0) }) else {
            throw ExcludeError.syncthing("its settings cannot be read")
        }
        self.key = key
        // By name: macOS lets an app use plain http with this Mac only.
        self.address = "http://localhost:\(port)"
        let folders = try document.nodes(forXPath: "/configuration/folder").compactMap { $0 as? XMLElement }
        ids = Dictionary(grouping: folders) { folder in
            Self.standard(folder.attribute(forName: "path")?.stringValue ?? "")
        }
        .mapValues { $0.compactMap { $0.attribute(forName: "id")?.stringValue } }
        active = folders.compactMap { folder in
            guard let id = folder.attribute(forName: "id")?.stringValue,
                  folder.elements(forName: "paused").first?.stringValue != "true" else { return nil }
            let path = folder.attribute(forName: "path")?.stringValue ?? id
            return (id, (Self.standard(path) as NSString).abbreviatingWithTildeInPath)
        }
    }

    /// One line for all folders. A folder that stopped copies nothing any more, and Syncthing only says so in its own page.
    static func finding(config: String) async -> Finding {
        func made(_ level: Finding.Level, _ detail: String, _ kind: String = "") -> Finding {
            Finding(id: "syncthing", name: "Syncthing", level: level, detail: detail, kind: kind)
        }
        struct Status: Decodable {
            let state: String
            let error: String?
        }
        do {
            let syncthing = try Syncthing(config: config)
            var stopped: [(name: String, why: String)] = []
            for folder in syncthing.active {
                let data = try await syncthing.call("GET", "status", ["folder": folder.id])
                let status = try JSONDecoder().decode(Status.self, from: data)
                if status.state == "error" { stopped.append((folder.name, explained(status.error ?? "unknown error"))) }
            }
            let count = syncthing.active.count
            guard let first = stopped.first else { return made(.good, "\(count) \(count == 1 ? "folder" : "folders")") }
            let which = stopped.count == 1 ? first.name : "\(stopped.count) of \(count) folders"
            return made(.problem, "\(which) stopped: \(first.why)", "stopped")
        } catch let error as URLError where error.code == .cannotConnectToHost {
            return made(.problem, "not running", "off")
        } catch { return made(.problem, error.localizedDescription, "error") }
    }

    /// Its most likely error, without the paths.
    static func explained(_ error: String) -> String {
        guard error.contains("insufficient space"), let match = error.firstMatch(of: /current ([\d.]+) ?% < required ([\d.]+) ?%/)
        else { return error.trimmingCharacters(in: .whitespacesAndNewlines) }
        return "disk too full, \(match.1) % free and it needs \(match.2) %"
    }

    private static func standard(_ path: String) -> String {
        URL(fileURLWithPath: path.expandingTilde).standardizedFileURL.path
    }

    /// By its place on this Mac: labels need not be unique, and a mix-up would delete in the wrong folder.
    func id(of folder: ExcludeGap.Folder) throws -> String {
        guard let found = ids[Self.standard(folder.root)], found.count == 1 else {
            throw ExcludeError.syncthing("no single folder at \(folder.root)")
        }
        return found[0]
    }

    /// With a "!" rule, a folder can count as ignored while something inside it is not.
    func refuseExceptions(in folder: ExcludeGap.Folder) async throws {
        struct Answer: Decodable { let expanded: [String]? }
        let data = try await call("GET", "ignores", ["folder": try id(of: folder)])
        let rules = try JSONDecoder().decode(Answer.self, from: data).expanded ?? []
        if rules.contains(where: Self.isException) { throw ExcludeError.hasExceptions }
    }

    static func isException(_ rule: String) -> Bool {
        rule.prefixMatch(of: /\s*(?:\(\?[a-z]\))*!/) != nil
    }

    /// Reads the ignore file again and looks at the path anew.
    func rescan(_ folder: ExcludeGap.Folder) async throws {
        _ = try await call("POST", "scan", ["folder": try id(of: folder), "sub": folder.relative])
    }

    func ignores(_ folder: ExcludeGap.Folder) async throws -> Bool {
        struct Answer: Decodable {
            struct Local: Decodable { let ignored: Bool }
            let local: Local
        }
        let data = try await call("GET", "file", ["folder": try id(of: folder), "file": folder.relative.precomposedStringWithCanonicalMapping])
        return try JSONDecoder().decode(Answer.self, from: data).local.ignored
    }

    private func call(_ method: String, _ name: String, _ query: [String: String]) async throws -> Data {
        guard var parts = URLComponents(string: "\(address)/rest/db/\(name)") else {
            throw ExcludeError.syncthing("bad address")
        }
        parts.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) }
        // Left alone by URLComponents, but read as a space by the server.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        guard let url = parts.url else { throw ExcludeError.syncthing("bad address") }
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = method
        request.setValue(key, forHTTPHeaderField: "X-API-Key")
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200 else {
            let why = String(decoding: data.prefix(200), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            throw ExcludeError.syncthing(why.isEmpty ? "error \(status)" : Self.explained(why))
        }
        return data
    }
}
