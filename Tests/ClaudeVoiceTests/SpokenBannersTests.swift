import Foundation
import Testing

@testable import ClaudeVoice

@MainActor
@Suite struct SpokenBannersTests {
    @Test func theTitleNamesTheSession() {
        #expect(SpokenBanners.banner("Bose session: the build is ready: flash it.")
            == .init(title: "Claude: Bose session", body: "The build is ready: flash it."))
        #expect(SpokenBanners.banner("All done.") == .init(title: "Claude", body: "All done."))
        #expect(SpokenBanners.banner("Bose session:") == .init(title: "Claude", body: "Bose session:"))
    }

    @Test func takesEachFreshSentenceOnceAndCleansUp() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let banners = SpokenBanners(directory: folder)
        banners.start()
        defer { banners.stop() }
        for (name, text) in [("1000-7.txt", "old"), ("2000-7.txt", "A: one\n"), ("2001-7.txt", "A: two\n"), (".8.tmp", "half")] {
            try text.write(to: folder.appendingPathComponent(name), atomically: false, encoding: .utf8)
        }
        let now = Date(timeIntervalSince1970: 2010)
        #expect(banners.take(now: now) == ["A: one", "A: two"])
        #expect(banners.take(now: now).isEmpty)
        banners.stop()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }
}
