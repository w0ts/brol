import Testing
@testable import BrolKit

struct ModuleSnapshotTests {
    private func snapshot(
        enabled: Bool = false, running: Bool = false, pending: Bool = false, failure: String? = nil,
        canEdit: Bool = false
    ) -> ModuleSnapshot {
        ModuleSnapshot(
            id: "A", title: "Alpha", isEnabled: enabled, isRunning: running, isPending: pending,
            failure: failure, canEdit: canEdit
        )
    }

    @Test func statusSaysOnOffPendingOrWhyNot() {
        #expect(snapshot().status == "Off")
        #expect(snapshot(enabled: true, running: true).status == "On")
        #expect(snapshot(pending: true).status == "Switching…")
        #expect(snapshot(enabled: true, failure: "quit X first").status == "Could not start: quit X first")
    }

    @Test func onlyAFailedStartCanBeRetried() {
        #expect(snapshot(enabled: true, failure: "no").canRetry)
        #expect(!snapshot(enabled: true, running: true).canRetry)
        #expect(!snapshot().canRetry)
        #expect(!snapshot(enabled: true, pending: true, failure: "no").canRetry)
    }

    @Test func aPaneThatCannotBeEditedSaysWhy() {
        #expect(snapshot().unavailableNote == "Switch Alpha on to edit its settings.")
        #expect(snapshot(enabled: true, running: true).unavailableNote == "These settings are not available right now.")
        #expect(snapshot(canEdit: true).unavailableNote == nil)
        #expect(snapshot(pending: true).unavailableNote == nil)
    }

    @Test func contentIsRebuiltOnlyWhenThePaneOrItsAvailabilityChanges() {
        let pane = PaneID.module("A")
        let off = PaneContentKey(pane: pane, modules: [snapshot()])
        let on = PaneContentKey(pane: pane, modules: [snapshot(running: true, canEdit: true)])
        let onWithANewFailure = PaneContentKey(pane: pane, modules: [snapshot(failure: "x", canEdit: true)])

        #expect(off != on)
        #expect(on == onWithANewFailure)
        #expect(!PaneContentKey(pane: pane, modules: [snapshot(pending: true, canEdit: true)]).canEdit)
        #expect(PaneContentKey(pane: .general, modules: []).canEdit)
    }
}
