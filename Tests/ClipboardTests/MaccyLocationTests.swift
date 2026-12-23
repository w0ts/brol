import Foundation
import Testing
@testable import Clipboard

struct MaccyLocationTests {
    private let home = URL(filePath: "/Users/someone", directoryHint: .isDirectory)
    private let support = URL(filePath: "/Users/someone/Library/Application Support/Brol", directoryHint: .isDirectory)

    @Test func usesTheFilesOfAnInstalledMaccyInPlace() {
        let location = MaccyLocation.resolve(home: home, brolSupport: support) { _ in true }

        let data = "/Users/someone/Library/Containers/org.p0deje.Maccy/Data/Library"
        #expect(location.store.path == "\(data)/Application Support/Maccy/Storage.sqlite")
        #expect(location.preferencesSuiteName == "\(data)/Preferences/org.p0deje.Maccy")
        #expect(location.sharedDirectory?.path == data)
    }

    @Test func keepsItsOwnFilesWhenMaccyWasNeverInstalled() {
        let location = MaccyLocation.resolve(home: home, brolSupport: support) { _ in false }

        #expect(location.store.path == "\(support.path)/Clipboard/Storage.sqlite")
        #expect(location.preferencesSuiteName == "\(support.path)/Clipboard/preferences")
        #expect(location.sharedDirectory == nil)
    }

    @Test func looksForTheContainerItself() {
        var asked: [String] = []
        _ = MaccyLocation.resolve(home: home, brolSupport: support) { asked.append($0.path); return false }

        #expect(asked == ["/Users/someone/Library/Containers/org.p0deje.Maccy"])
    }

    @Test func standaloneMaccyConflicts() {
        #expect(MaccyLocation.isStandaloneRunning(in: ["com.apple.finder", "org.p0deje.Maccy"]))
        #expect(!MaccyLocation.isStandaloneRunning(in: ["com.apple.finder", "io.github.w0ts.brol"]))
    }
}
