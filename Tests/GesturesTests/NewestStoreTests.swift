import Foundation
import Testing
@testable import Gestures

@Suite struct NewestStoreTests {
    @Test func theStoreLastWrittenThroughItsLogIsTheNewest() throws {
        let files = FileManager.default
        let folder = files.temporaryDirectory.appendingPathComponent("brol-newest-\(UUID().uuidString)")
        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? files.removeItem(at: folder) }
        func write(_ name: String, at seconds: TimeInterval) throws {
            let path = folder.appendingPathComponent(name).path
            #expect(files.createFile(atPath: path, contents: Data()))
            try files.setAttributes([.modificationDate: Date(timeIntervalSince1970: seconds)], ofItemAtPath: path)
        }
        try write("btt_data_store.version_1", at: 2000)
        try write("btt_data_store.version_2", at: 1000)
        try write("btt_data_store.version_2-wal", at: 3000)
        #expect(BTTStore.newestStore(in: folder)?.lastPathComponent == "btt_data_store.version_2")
    }
}
