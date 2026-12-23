import CoreData
import Foundation
import SwiftData

/// Run before any of Maccy's code touches the files: that code crashes on a store it cannot open, converts one of
/// an older schema, and trims the history to 200 items when it silently gets no preferences.
nonisolated enum DataPreflight {
    enum Failure: LocalizedError, Equatable {
        case accessDenied
        case preferencesUnreadable
        case incompatibleStore

        var errorDescription: String? {
            switch self {
            case .accessDenied:
                "macOS did not let Brol read Maccy's data; allow it (or give Brol Full Disk Access)"
            case .preferencesUnreadable:
                "Maccy's settings cannot be read, so its history is left alone"
            case .incompatibleStore:
                "the history was written by another Maccy version; Brol will not convert it"
            }
        }
    }

    /// The keys the preferences system holds for the location; registered default values do not count.
    static func persistedKeys(of location: MaccyLocation) -> Set<String> {
        let domain = UserDefaults.standard.persistentDomain(forName: location.preferencesSuiteName)
        return domain.map { Set($0.keys) } ?? []
    }

    static func check(_ location: MaccyLocation, persistedKeys: Set<String>) throws {
        if let shared = location.sharedDirectory {
            do {
                _ = try FileManager.default.contentsOfDirectory(atPath: shared.path)
            } catch {
                throw Failure.accessDenied
            }
        }
        let hasStore = FileManager.default.fileExists(atPath: location.store.path)
        try checkPreferences(at: location.preferencesFile, required: hasStore, seen: persistedKeys)
        if hasStore { try checkSchema(of: location.store) }
    }

    private static func checkPreferences(at file: URL, required: Bool, seen: Set<String>) throws {
        guard FileManager.default.fileExists(atPath: file.path) else {
            if required { throw Failure.preferencesUnreadable }
            return
        }
        guard let data = try? Data(contentsOf: file),
              let stored = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              seen.isSuperset(of: stored.keys)
        else { throw Failure.preferencesUnreadable }
    }

    /// Reads only the store's metadata: nothing is opened for writing and no row is read.
    private static func checkSchema(of store: URL) throws {
        guard let model = NSManagedObjectModel.makeManagedObjectModel(for: [HistoryItem.self, HistoryItemContent.self]),
              let metadata = try? NSPersistentStoreCoordinator.metadataForPersistentStore(type: .sqlite, at: store),
              model.isConfiguration(withName: nil, compatibleWithStoreMetadata: metadata)
        else { throw Failure.incompatibleStore }
    }
}
