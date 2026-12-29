import Foundation
import Testing
@testable import Murmuration

/// What MirrorKit does has its own tests. Here nothing starts it: it would look for goggles.
@MainActor
@Suite struct MurmurationTests {
    @Test func withoutItsProgramsItStaysOffAndSaysSo() throws {
        let name = "murmuration-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let module = MurmurationModule(helpers: URL(filePath: "/nowhere"), defaults: defaults)
        #expect(throws: MurmurationModule.Incomplete.self) { try module.start() }
        #expect(module.menuItems().isEmpty)
        #expect(module.statusImage == nil && !module.isStatusUrgent)
        module.stop()
    }
}
