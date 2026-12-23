import AppKit
import Foundation
import SQLite3
import Testing
@testable import Gestures

struct BTTImportTests {
    private let line = stroke([(0, 0), (90, 0)])

    private func row(
        shortcut: String? = "55,13", action: Int = -1, enabled: Bool = true, appSpecific: Bool = false,
        presetActive: Bool = true, name: String = "C"
    ) -> BTTRow {
        BTTRow(
            name: name, templates: [line], shortcut: shortcut, action: action, isEnabled: enabled,
            isAppSpecific: appSpecific, isPresetActive: presetActive
        )
    }

    @Test func keyListsBecomeShortcuts() {
        #expect(BTTImport.shortcut(from: "59,58,55,123")?.label == "⌃⌥⌘←")
        #expect(BTTImport.shortcut(from: "55,30")?.label == "⌘]")
        #expect(BTTImport.shortcut(from: "56,48")?.label == "⇧⇥")
        #expect(BTTImport.shortcut(from: "-1") == nil)
        #expect(BTTImport.shortcut(from: "55") == nil)
        #expect(BTTImport.shortcut(from: "55,13,12") == nil)
        #expect(BTTImport.shortcut(from: nil) == nil)
    }

    @Test func rowsWithoutAShortcutAreSkippedAndNamed() {
        let report = BTTImport.convert([row(), row(shortcut: "-1", action: 23, name: "down-right"), row(appSpecific: true)])
        #expect(report.gestures.map(\.name) == ["C"])
        #expect(report.skipped == ["down-right: Play/Pause is not a keyboard shortcut", "C: set for one app only"])
    }

    @Test func switchedOffRowsAndPresetsImportSwitchedOff() {
        let report = BTTImport.convert([row(enabled: false), row(presetActive: false)])
        #expect(report.gestures.map(\.isEnabled) == [false, false])
    }

    @Test func importingTwiceAddsNothing() {
        let first = BTTImport.convert([row()]).gestures
        let again = BTTImport.merge(BTTImport.convert([row()]).gestures, into: first)
        #expect(again == first)
        let other = BTTImport.merge(BTTImport.convert([row(shortcut: "55,4")]).gestures, into: first)
        #expect(other.count == 2)
    }

    @Test func archivedPathsBecomeScreenPoints() throws {
        let path = NSBezierPath()
        path.move(to: NSPoint(x: 10, y: 100))
        path.line(to: NSPoint(x: 10, y: 20))
        path.line(to: NSPoint(x: 80, y: 20))
        let data = try NSKeyedArchiver.archivedData(withRootObject: [path], requiringSecureCoding: true)
        // AppKit's y grows upwards; on screen "down" is a growing y.
        let templates = try BTTPaths.templates(from: data)
        #expect(templates == [[GesturePoint(x: 10, y: -100), GesturePoint(x: 10, y: -20), GesturePoint(x: 80, y: -20)]])
    }

    @Test func theStoreIsReadFromACopyAndOnlyDrawnGestures() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("btt-test-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = folder.appendingPathComponent("btt_data_store.version_1")
        try makeStore(at: store)
        #expect(BTTStore.newestStore(in: folder)?.lastPathComponent == store.lastPathComponent)
        let rows = try BTTStore.rows(copying: store)
        #expect(rows.map(\.name) == ["right"])
        #expect(rows.first?.shortcut == "55,13")
        #expect(rows.first?.templates.first?.count == 2)
        #expect(rows.first?.isEnabled == true)
    }

    private func makeStore(at url: URL) throws {
        let path = NSBezierPath()
        path.move(to: .zero)
        path.line(to: NSPoint(x: 90, y: 0))
        let data = try NSKeyedArchiver.archivedData(withRootObject: [path], requiringSecureCoding: true)
        let hex = data.map { String(format: "%02x", $0) }.joined()
        var database: OpaquePointer?
        #expect(sqlite3_open(url.path, &database) == SQLITE_OK)
        defer { sqlite3_close(database) }
        let sql = """
        CREATE TABLE ZBTTBASEENTITY (Z_PK INTEGER PRIMARY KEY, ZGESTURETYPE INTEGER, ZTRAIT INTEGER,
          ZBELONGSTOPRESET2 INTEGER, ZBELONGSTOAPP INTEGER, ZSHORTCUT TEXT, ZACTION INTEGER, ZENABLEDNEW INTEGER,
          ZISENABLED INTEGER, ZORDER INTEGER, ZACTIVATED INTEGER, ZBEZIERNAME TEXT, ZBEZIERPATH BLOB);
        INSERT INTO ZBTTBASEENTITY (Z_PK, ZACTIVATED) VALUES (1, 1);
        INSERT INTO ZBTTBASEENTITY (Z_PK, ZBEZIERNAME, ZBEZIERPATH) VALUES (2, 'right', x'\(hex)');
        INSERT INTO ZBTTBASEENTITY (Z_PK, ZGESTURETYPE, ZTRAIT, ZBELONGSTOPRESET2, ZSHORTCUT, ZACTION,
          ZENABLEDNEW, ZISENABLED) VALUES (3, 620, 2, 1, '55,13', -1, 1, 1), (4, 100, NULL, 1, '55,12', -1, 1, 1);
        """
        #expect(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }
}
