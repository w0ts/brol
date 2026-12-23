import AppKit
import SQLite3

/// BetterTouchTool keeps a drawing as an archived array of paths.
enum BTTPaths {
    /// Upstream's y grows upwards; ours grows downwards.
    static func templates(from data: Data) throws -> [[GesturePoint]] {
        let paths = try NSKeyedUnarchiver.unarchivedArrayOfObjects(ofClass: NSBezierPath.self, from: data) ?? []
        return paths.map(points).filter { $0.count > 1 }
    }

    private static func points(of path: NSBezierPath) -> [GesturePoint] {
        var buffer = [NSPoint](repeating: .zero, count: 3)
        return (0..<path.elementCount).compactMap { index in
            let kind = path.element(at: index, associatedPoints: &buffer)
            switch kind {
            case .moveTo, .lineTo: return GesturePoint(x: buffer[0].x, y: -buffer[0].y)
            case .cubicCurveTo: return GesturePoint(x: buffer[2].x, y: -buffer[2].y)
            case .quadraticCurveTo: return GesturePoint(x: buffer[1].x, y: -buffer[1].y)
            case .closePath: return nil
            @unknown default: return nil
            }
        }
    }
}

enum BTTStoreError: LocalizedError {
    case notFound
    case unreadable(String)

    var errorDescription: String? {
        switch self {
        case .notFound: "No BetterTouchTool data was found on this Mac."
        case .unreadable(let why): "BetterTouchTool's data cannot be read: \(why)"
        }
    }
}

/// Reads the drawn gestures, and nothing else, from a private copy of BetterTouchTool's database.
enum BTTStore {
    static var folder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("BetterTouchTool")
    }

    private static let drawnGesture = 620
    private static let query = """
    SELECT t.ZBEZIERNAME, t.ZBEZIERPATH, g.ZSHORTCUT, g.ZACTION, g.ZENABLEDNEW, g.ZISENABLED, g.ZBELONGSTOAPP,
      p.ZACTIVATED
    FROM ZBTTBASEENTITY g
    JOIN ZBTTBASEENTITY t ON t.Z_PK = g.ZTRAIT
    LEFT JOIN ZBTTBASEENTITY p ON p.Z_PK = g.ZBELONGSTOPRESET2
    WHERE g.ZGESTURETYPE = \(drawnGesture)
    ORDER BY g.ZORDER, g.Z_PK
    """

    static func newestStore(in folder: URL) -> URL? {
        let key = URLResourceKey.contentModificationDateKey
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [key])) ?? []
        return files
            .filter { $0.lastPathComponent.hasPrefix("btt_data_store.version_") }
            .filter { !$0.lastPathComponent.hasSuffix("-shm") && !$0.lastPathComponent.hasSuffix("-wal") }
            .max { lastWrite($0) < lastWrite($1) }
    }

    /// SQLite writes to the log first, so a store in use can have an old main file.
    private static func lastWrite(_ store: URL) -> Date {
        max(modified(store), modified(URL(fileURLWithPath: store.path + "-wal")))
    }

    private static func modified(_ url: URL) -> Date {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
    }

    /// BetterTouchTool's own files are only copied; the copy is removed before returning.
    static func rows(copying store: URL) throws -> [BTTRow] {
        let files = FileManager.default
        let scratch = files.temporaryDirectory.appendingPathComponent("brol-btt-\(UUID().uuidString)")
        try files.createDirectory(at: scratch, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer {
            do {
                try files.removeItem(at: scratch)
            } catch {
                NSLog("Brol Gestures: the copy of BetterTouchTool's data stays at %@", scratch.path)
            }
        }
        let copy = scratch.appendingPathComponent("store")
        try files.copyItem(at: store, to: copy)
        let log = store.path + "-wal"
        if files.fileExists(atPath: log) { try files.copyItem(atPath: log, toPath: copy.path + "-wal") }
        return try read(copy)
    }

    private static func read(_ url: URL) throws -> [BTTRow] {
        var database: OpaquePointer?
        defer { sqlite3_close(database) }
        // Read and write, on the copy, so that SQLite can take in the write-ahead log.
        guard sqlite3_open_v2(url.path, &database, SQLITE_OPEN_READWRITE, nil) == SQLITE_OK else {
            throw failure(database)
        }
        var statement: OpaquePointer?
        defer { sqlite3_finalize(statement) }
        guard sqlite3_prepare_v2(database, query, -1, &statement, nil) == SQLITE_OK else { throw failure(database) }
        var rows: [BTTRow] = []
        var result = sqlite3_step(statement)
        while result == SQLITE_ROW {
            rows.append(row(statement))
            result = sqlite3_step(statement)
        }
        guard result == SQLITE_DONE else { throw failure(database) }
        return rows
    }

    private static func row(_ statement: OpaquePointer?) -> BTTRow {
        func text(_ column: Int32) -> String? {
            sqlite3_column_text(statement, column).map { String(cString: $0) }
        }
        func number(_ column: Int32) -> Int? {
            sqlite3_column_type(statement, column) == SQLITE_NULL ? nil : Int(sqlite3_column_int64(statement, column))
        }
        let path = sqlite3_column_blob(statement, 1).map {
            Data(bytes: $0, count: Int(sqlite3_column_bytes(statement, 1)))
        }
        // A drawing that does not decode is reported by the import as unreadable.
        let templates = path.flatMap { try? BTTPaths.templates(from: $0) } ?? []
        return BTTRow(
            name: text(0) ?? "Gesture", templates: templates, shortcut: text(2), action: number(3) ?? -1,
            isEnabled: number(4) != 0 && number(5) != 0, isAppSpecific: number(6) != nil,
            isPresetActive: number(7) != 0
        )
    }

    private static func failure(_ database: OpaquePointer?) -> BTTStoreError {
        .unreadable(sqlite3_errmsg(database).map { String(cString: $0) } ?? "unknown error")
    }
}
