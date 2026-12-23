import Testing
@testable import BrolKit

@Suite struct PermissionRetryTests {
    @Test func retriesOnceTheMissingPermissionIsGranted() {
        var retry = PermissionRetry()
        retry.failed("Windows", needing: [.accessibility], isGranted: { _ in false })
        #expect(retry.ready(isGranted: { _ in false }).isEmpty)
        #expect(retry.ready(isGranted: { _ in true }) == ["Windows"])
        #expect(retry.ready(isGranted: { _ in true }).isEmpty)
        #expect(retry.isEmpty)
    }

    @Test func leavesAFailureThatHadEveryPermission() {
        var retry = PermissionRetry()
        retry.failed("Clipboard", needing: [.accessibility], isGranted: { _ in true })
        retry.failed("Launcher", needing: [], isGranted: { _ in false })
        #expect(retry.isEmpty)
    }
}
