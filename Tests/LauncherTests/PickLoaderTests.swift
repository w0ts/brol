import CapsCanaveralCore
import Foundation
import Testing

@testable import Launcher

@Suite struct PickLoaderTests {
    private func temporaryStore(contents: String?) throws -> PickStore {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("picks.json")
        if let contents { try Data(contents.utf8).write(to: url) }
        return PickStore(fileURL: url)
    }

    @Test func missingFileGivesEmptyWritableMemory() throws {
        let loaded = PickLoader.load(try temporaryStore(contents: nil), now: Date(timeIntervalSince1970: 0))
        #expect(loaded.memory == PickMemory())
        #expect(loaded.isWritable)
        #expect(loaded.problem == nil)
    }

    @Test func readableFileIsReadInPlace() throws {
        let store = try temporaryStore(contents: nil)
        try store.save(PickMemory(picks: ["te": "/Applications/Terminal.app"]))
        let loaded = PickLoader.load(store, now: Date())
        #expect(loaded.memory.picks == ["te": "/Applications/Terminal.app"])
        #expect(loaded.problem == nil)
    }

    @Test func unreadableFileIsMovedAsideNotOverwritten() throws {
        let store = try temporaryStore(contents: "not json")
        let loaded = PickLoader.load(store, now: Date(timeIntervalSince1970: 42))
        let aside = store.fileURL.deletingLastPathComponent().appendingPathComponent("picks.unreadable-42.json")
        #expect(FileManager.default.fileExists(atPath: aside.path))
        #expect(!FileManager.default.fileExists(atPath: store.fileURL.path))
        #expect(loaded.isWritable)
        #expect(loaded.problem != nil)
    }
}
