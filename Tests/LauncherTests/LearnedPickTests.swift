import CapsCanaveralCore
import Foundation
import Testing
@testable import Launcher

struct LearnedPickTests {
    private let memory = PickMemory()
        .recording(query: "te", path: "/Applications/Terminal.app", at: Date(timeIntervalSince1970: 1))
        .recording(query: "ca", path: "/Applications/Calendar.app", at: Date(timeIntervalSince1970: 2))

    @Test func picksAreListedByTypedTextWithTheAppName() {
        let list = LearnedPick.list(memory, apps: [])

        #expect(list == [LearnedPick(typed: "ca", appName: "Calendar"), LearnedPick(typed: "te", appName: "Terminal")])
    }

    @Test func oneCanBeForgottenAlone() {
        let after = memory.removingPick(typed: "te")

        #expect(LearnedPick.list(after, apps: []).map(\.typed) == ["ca"])
        #expect(after.lastLaunched == memory.lastLaunched)
        #expect(memory.picks.count == 2)
    }
}
