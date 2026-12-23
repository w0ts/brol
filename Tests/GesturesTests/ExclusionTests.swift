import Testing
@testable import Gestures

struct ExclusionTests {
    private let terminal = "/Applications/Term.app"

    private func excluded(_ rules: [ExclusionRule], app: String?, title: WindowTitle = .none) -> Bool {
        Exclusions(rules: rules).excludes(appPath: app, title: { title })
    }

    @Test func anAppRuleMatchesThatAppOnly() {
        let rules = [ExclusionRule(appPath: terminal + "/")]
        #expect(excluded(rules, app: terminal))
        #expect(!excluded(rules, app: "/Applications/Other.app"))
        #expect(!excluded(rules, app: nil))
    }

    @Test func aTitleRuleMatchesASubstringWhateverTheCase() {
        let rules = [ExclusionRule(titleContains: "remote desk")]
        #expect(excluded(rules, app: nil, title: .title("My Remote Desktop 2")))
        #expect(!excluded(rules, app: terminal, title: .title("Notes")))
        #expect(!excluded(rules, app: terminal, title: .none))
    }

    @Test func aRuleWithBothNeedsBoth() {
        let rules = [ExclusionRule(appPath: terminal, titleContains: "vim")]
        #expect(excluded(rules, app: terminal, title: .title("vim notes")))
        #expect(!excluded(rules, app: terminal, title: .title("zsh")))
        #expect(!excluded(rules, app: "/Applications/Other.app", title: .title("vim notes")))
    }

    @Test func aTitleThatCouldNotBeReadInTimeLeavesTheButtonAlone() {
        #expect(excluded([ExclusionRule(titleContains: "x")], app: terminal, title: .timedOut))
        #expect(!excluded([ExclusionRule(appPath: "/A.app", titleContains: "x")], app: terminal, title: .timedOut))
    }

    @Test func emptyAndSwitchedOffRulesExcludeNothing() {
        #expect(!excluded([ExclusionRule()], app: terminal, title: .title("a")))
        #expect(!excluded([ExclusionRule(appPath: "  ", titleContains: "")], app: terminal, title: .title("a")))
        #expect(!excluded([ExclusionRule(appPath: terminal, isEnabled: false)], app: terminal))
    }

    @Test func theTitleIsOnlyReadWhenARuleNeedsIt() {
        var reads = 0
        let rules = Exclusions(rules: [ExclusionRule(appPath: terminal), ExclusionRule(appPath: "/B.app", titleContains: "x")])
        _ = rules.excludes(appPath: "/C.app", title: { reads += 1; return .none })
        #expect(reads == 0)
    }

    @Test func theFrontmostOrdinaryWindowUnderThePointerWins() {
        let windows = [
            ScreenWindow(pid: 1, layer: 20, alpha: 1, x: 0, y: 0, width: 900, height: 900),   // the Dock's sheet
            ScreenWindow(pid: 2, layer: 0, alpha: 0, x: 0, y: 0, width: 900, height: 900),    // invisible
            ScreenWindow(pid: 9, layer: 0, alpha: 1, x: 0, y: 0, width: 900, height: 900),    // Brol itself
            ScreenWindow(pid: 3, layer: 0, alpha: 1, x: 500, y: 0, width: 100, height: 100),  // elsewhere
            ScreenWindow(pid: 4, layer: 3, alpha: 1, x: 0, y: 0, width: 100, height: 100),
            ScreenWindow(pid: 5, layer: 0, alpha: 1, x: 0, y: 0, width: 900, height: 900),
        ]
        #expect(ScreenWindow.owner(at: GesturePoint(x: 50, y: 50), in: windows, ignoring: 9) == 4)
        #expect(ScreenWindow.owner(at: GesturePoint(x: 300, y: 300), in: windows, ignoring: 9) == 5)
        #expect(ScreenWindow.owner(at: GesturePoint(x: 2000, y: 0), in: windows, ignoring: 9) == nil)
    }
}
