import Defaults
import Foundation
import Testing
@testable import Clipboard

/// The patches in Maccy's sources: its settings and its store come from the configured location. This is the only
/// test that configures `MaccyData`, which can be done once per process, and always with a temporary directory.
@MainActor
struct RedirectTests {
    @Test func maccysSettingsAndStoreFollowTheConfiguredLocation() throws {
        // The store stays open until the process ends, so the folder of the previous run is removed instead.
        let directory = FileManager.default.temporaryDirectory.appending(path: "brol-redirect-tests")
        try? FileManager.default.removeItem(at: directory)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appending(path: "preferences.plist")
        let stored: [String: Any] = ["ignoredApps": ["com.example.passwords"], "historySize": 999]
        try PropertyListSerialization.data(fromPropertyList: stored, format: .binary, options: 0).write(to: file)

        MaccyData.configure(MaccyLocation(
            preferencesSuiteName: directory.appending(path: "preferences").path,
            store: directory.appending(path: "Storage.sqlite"),
            sharedDirectory: directory
        ))

        #expect(Defaults[.ignoredApps] == ["com.example.passwords"])
        #expect(Defaults[.size] == 999)
        #expect(Defaults[.ignoredPasteboardTypes].contains("com.agilebits.onepassword"))

        _ = Storage.shared.context
        #expect(FileManager.default.fileExists(atPath: directory.appending(path: "Storage.sqlite").path))
    }
}
