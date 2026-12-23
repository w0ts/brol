import Testing

@testable import Widgets

@Suite struct WidgetsSharingTests {
    @Test func aTeamPrefixedGroupCanBeShared() {
        #expect(WidgetsSharing.isUsable(appGroup: "ABCDE12345.group.com.example.MyWidgets"))
    }

    @Test func anAdHocBuildHasNoTeamAndCannotShare() {
        #expect(!WidgetsSharing.isUsable(appGroup: ".group.com.example.MyWidgets"))
        #expect(!WidgetsSharing.isUsable(appGroup: ""))
        #expect(!WidgetsSharing.isUsable(appGroup: "-.group.com.example.MyWidgets"))
    }
}
