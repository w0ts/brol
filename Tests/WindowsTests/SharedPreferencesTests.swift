import AppKit
import Foundation
import MASShortcut
import Testing
@testable import Rectangle

/// Runs against a throwaway suite; the real Rectangle domain is never opened.
/// Only this name is ever cleared.
private let testSuiteName = "io.github.w0ts.brol.tests.rectangle-\(ProcessInfo.processInfo.processIdentifier)"

private let testSuite: Void = RectangleStore.useTestSuite(testSuiteName)

private func freshStore() -> Foundation.UserDefaults {
    _ = testSuite
    RectangleStore.defaults.removePersistentDomain(forName: testSuiteName)
    return RectangleStore.defaults
}

@Suite(.serialized)
final class SharedPreferencesTests {
    deinit {
        _ = testSuite
        RectangleStore.defaults.removePersistentDomain(forName: testSuiteName)
    }

    @Test func upstreamSettingsAreWrittenToTheSuite() {
        let store = freshStore()
        Defaults.gapSize.value = 7
        #expect(store.float(forKey: "gapSize") == 7)
        #expect(Foundation.UserDefaults().object(forKey: "gapSize") == nil)
    }

    @Test func upstreamStandardDefaultsAreRectanglesDomain() {
        let store = freshStore()
        TodoManager.initToggleShortcut()
        #expect(store.dictionary(forKey: TodoManager.toggleDefaultsKey) != nil)
        #expect(Foundation.UserDefaults().object(forKey: TodoManager.toggleDefaultsKey) == nil)
    }

    @Test @MainActor func shortcutViewReadsAndWritesTheSuite() {
        let store = freshStore()
        store.set(["keyCode": 123, "modifierFlags": 786432], forKey: "leftHalf")
        let view = Rectangle.MASShortcutView()
        view.setAssociatedUserDefaultsKey("leftHalf", withTransformerName: MASDictionaryTransformerName)
        #expect(view.shortcutValue?.keyCode == 123)
        #expect(view.associatedUserDefaultsKey == "leftHalf")
        view.associatedUserDefaultsKey = nil
        #expect(view.associatedUserDefaultsKey == nil)
    }

    @Test func storedShortcutsAreReadThroughUpstream() {
        let store = freshStore()
        store.set(["keyCode": 124, "modifierFlags": 786432], forKey: "rightHalf")
        #expect(ShortcutCycle.shortcut(forDefaultsKey: "rightHalf")?.keyCode == 124)
    }

    @Test func eventMonitorsHoldNothingWhileSuspended() {
        // The host starts suspended, so nothing is installed on this Mac by the test.
        #expect(RectangleHost.isSuspended)
        let monitor = PassiveEventMonitor(mask: .leftMouseDown) { _ in }
        monitor.start()
        #expect(!monitor.running)
        #expect(RectangleHooks.wanted.contains { $0 === monitor })
        monitor.stop()
        #expect(!RectangleHooks.wanted.contains { $0 === monitor })
    }

    /// A fake monitor records what would become a hot key, so nothing is registered on this Mac.
    @Test @MainActor func shortcutBinderFollowsTheSuiteAndLetsGoWhenSuspended() throws {
        let store = freshStore()
        store.set(["keyCode": 123, "modifierFlags": 786432], forKey: "leftHalf")
        let monitor = try #require(RecordingMonitor.make())
        let binder = Rectangle.MASShortcutBinder()
        binder.shortcutMonitor = monitor
        RectangleHost.isSuspended = false
        defer { RectangleHost.isSuspended = true }

        binder.bindShortcut(withDefaultsKey: "leftHalf") {}
        #expect(recordedKeyCodes == [123])
        store.set(["keyCode": 124, "modifierFlags": 786432], forKey: "leftHalf")
        #expect(recordedKeyCodes == [124])

        RectangleHost.isSuspended = true
        binder.bindShortcut(withDefaultsKey: "leftHalf") {}
        #expect(recordedKeyCodes == [])
    }

    /// An upstream update has to bump the constants in `RectangleHost`.
    @Test func versionMatchesTheSubmodule() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let project = try String(contentsOf: root.appending(path: "Vendor/Rectangle/Rectangle.xcodeproj/project.pbxproj"), encoding: .utf8)
        #expect(project.contains("MARKETING_VERSION = \(RectangleHost.upstreamVersion);"))
        #expect(project.contains("CURRENT_PROJECT_VERSION = \(RectangleHost.upstreamBuild);"))
    }
}

/// Kept outside the class: the monitor's `init` is unavailable, so it is made without Swift's.
private nonisolated(unsafe) var recordedKeyCodes: [Int] = []

private final class RecordingMonitor: MASShortcutMonitor {
    static func make() -> RecordingMonitor? {
        perform(NSSelectorFromString("new"))?.takeRetainedValue() as? RecordingMonitor
    }

    override func register(_ shortcut: MASShortcut!, withAction action: (() -> Void)!) -> Bool {
        recordedKeyCodes = recordedKeyCodes + [shortcut.keyCode]
        return true
    }

    override func unregisterShortcut(_ shortcut: MASShortcut!) {
        recordedKeyCodes = recordedKeyCodes.filter { $0 != shortcut?.keyCode }
    }
}
