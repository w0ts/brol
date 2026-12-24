import CoreData
import Foundation
import SwiftData
import Testing
@testable import Clipboard

/// Everything here is synthetic and lives in a temporary directory; the user's files are never touched.
@MainActor
final class DataPreflightTests {
    private let directory: URL

    init() throws {
        directory = FileManager.default.temporaryDirectory.appending(path: "brol-clipboard-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private func location(shared: Bool = true) -> MaccyLocation {
        MaccyLocation(
            preferencesSuiteName: directory.appending(path: "preferences").path,
            store: directory.appending(path: "Storage.sqlite"),
            sharedDirectory: shared ? directory : nil
        )
    }

    private func writeStore() throws {
        let configuration = ModelConfiguration(url: location().store)
        let container = try ModelContainer(for: HistoryItem.self, configurations: configuration)
        let content = HistoryItemContent(type: "public.utf8-plain-text", value: Data("synthetic".utf8))
        let item = HistoryItem(contents: [content])
        container.mainContext.insert(item)
        try container.mainContext.save()
    }

    /// SwiftData may still move its log into the store after `writeStore` returns; here everything is written on return.
    private func writeClosedStore() throws {
        let model = try #require(NSManagedObjectModel.makeManagedObjectModel(for: [HistoryItem.self, HistoryItemContent.self]))
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(type: .sqlite, at: location().store)
        let context = NSManagedObjectContext(concurrencyType: .mainQueueConcurrencyType)
        context.persistentStoreCoordinator = coordinator
        let item = NSEntityDescription.insertNewObject(forEntityName: "HistoryItem", into: context)
        item.setValue("synthetic", forKey: "title")
        try context.save()
        try coordinator.remove(store)
    }

    private func writeForeignStore() throws {
        let attribute = NSAttributeDescription()
        attribute.name = "somethingNew"
        attribute.attributeType = .stringAttributeType
        attribute.isOptional = true
        let entity = NSEntityDescription()
        entity.name = "HistoryItem"
        entity.properties = [attribute]
        let model = NSManagedObjectModel()
        model.entities = [entity]
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)
        let store = try coordinator.addPersistentStore(type: .sqlite, at: location().store)
        try coordinator.remove(store)
    }

    private func writePreferences(_ values: [String: Any]) throws {
        let data = try PropertyListSerialization.data(fromPropertyList: values, format: .binary, options: 0)
        try data.write(to: directory.appending(path: "preferences.plist"))
    }

    private func check(_ location: MaccyLocation) throws {
        try DataPreflight.check(location, persistedKeys: DataPreflight.persistedKeys(of: location))
    }

    @Test func freshOwnDirectoryPasses() throws {
        try check(location(shared: false))
    }

    @Test func aStoreWithItsPreferencesPasses() throws {
        try writeStore()
        try writePreferences(["historySize": 999, "ignoredApps": ["com.example.passwords"]])

        try check(location())
    }

    @Test func thePreferencesSystemSeesTheKeysOfTheFile() throws {
        try writePreferences(["ignoredApps": ["com.example.passwords"], "historySize": 999])

        #expect(DataPreflight.persistedKeys(of: location()) == ["ignoredApps", "historySize"])
    }

    /// Without its preferences the history size would fall back to 200 and older items would be deleted.
    @Test func refusesAStoreWithoutPreferences() throws {
        try writeStore()

        #expect(throws: DataPreflight.Failure.preferencesUnreadable) { try check(location()) }
    }

    @Test func refusesWhenTheFileIsNotSeen() throws {
        try writePreferences(["historySize": 999])

        #expect(throws: DataPreflight.Failure.preferencesUnreadable) {
            try DataPreflight.check(location(), persistedKeys: [])
        }
    }

    @Test func refusesAStoreOfAnotherSchema() throws {
        try writeForeignStore()
        try writePreferences(["historySize": 999])

        #expect(throws: DataPreflight.Failure.incompatibleStore) { try check(location()) }
    }

    @Test func refusesAnUnreadableSharedDirectory() throws {
        let missing = MaccyLocation(
            preferencesSuiteName: directory.appending(path: "preferences").path,
            store: directory.appending(path: "Storage.sqlite"),
            sharedDirectory: directory.appending(path: "not-there")
        )

        #expect(throws: DataPreflight.Failure.accessDenied) { try check(missing) }
    }

    @Test func checkingLeavesTheStoreUnchanged() throws {
        try writeClosedStore()
        try writePreferences(["historySize": 999])
        let before = try Data(contentsOf: location().store)

        try check(location())

        #expect(try Data(contentsOf: location().store) == before)
    }
}
