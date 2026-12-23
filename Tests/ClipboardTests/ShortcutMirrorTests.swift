import Foundation
import Testing
@testable import Clipboard

struct ShortcutMirrorTests {
    /// A suite held in a temporary file, removed again after `body`.
    private func withSuites(_ body: (UserDefaults, UserDefaults) -> Void) throws {
        let paths = ["maccy", "brol"].map {
            FileManager.default.temporaryDirectory.appending(path: "brol-shortcuts-\($0)-\(UUID().uuidString)").path
        }
        defer {
            for path in paths {
                UserDefaults.standard.removePersistentDomain(forName: path)
                try? FileManager.default.removeItem(atPath: path + ".plist")
            }
        }
        body(try #require(UserDefaults(suiteName: paths[0])), try #require(UserDefaults(suiteName: paths[1])))
    }

    @Test func copiesMaccysShortcutsAndLeavesOtherKeys() throws {
        try withSuites { maccy, brol in
            maccy.set("{\"synthetic\":1}", forKey: "KeyboardShortcuts_popup")
            maccy.set(false, forKey: "KeyboardShortcuts_delete")
            maccy.set(5, forKey: "unrelatedKey")

            ShortcutMirror.copy(from: maccy, to: brol)

            #expect(brol.string(forKey: "KeyboardShortcuts_popup") == "{\"synthetic\":1}")
            #expect(brol.object(forKey: "KeyboardShortcuts_delete") as? Bool == false)
            #expect(brol.object(forKey: "unrelatedKey") == nil)
            #expect(brol.object(forKey: "KeyboardShortcuts_pin") == nil)
        }
    }

    @Test func keepsWhatMaccyNeverStored() throws {
        try withSuites { maccy, brol in
            brol.set("kept", forKey: "KeyboardShortcuts_pin")

            ShortcutMirror.copy(from: maccy, to: brol)

            #expect(brol.string(forKey: "KeyboardShortcuts_pin") == "kept")
        }
    }
}
