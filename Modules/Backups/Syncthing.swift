import Foundation

/// The Syncthing on this Mac, through its own local interface.
struct Syncthing: Sendable {
    private let address: String
    private let key: String
    /// Folder ids by path.
    private let ids: [String: [String]]

    /// The key is only read when it is used, and goes nowhere else.
    init(config path: String) throws {
        let document = try XMLDocument(contentsOf: URL(fileURLWithPath: path))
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
            throw ExcludeError.syncthing(why.isEmpty ? "error \(status)" : why)
        }
        return data
    }
}
