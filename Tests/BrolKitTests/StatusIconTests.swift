import AppKit
import Testing
@testable import BrolKit

@MainActor
@Suite struct StatusIconTests {
    private final class Module: BrolModule {
        let id = "test", title = "Test"
        var onChange: () -> Void = {}
        let statusImage: NSImage?
        let isStatusUrgent: Bool
        init(_ image: NSImage?, urgent: Bool = false) { (statusImage, isStatusUrgent) = (image, urgent) }
        func start() throws {}
        func stop() {}
    }

    @Test func anUrgentIconGoesBeforeAnEarlierOne() {
        let (muted, screen) = (NSImage(), NSImage())
        #expect(StatusIcon.image(of: [Module(muted), Module(screen, urgent: true)]) === screen)
        #expect(StatusIcon.image(of: [Module(nil), Module(muted), Module(nil, urgent: true)]) === muted)
        #expect(StatusIcon.image(of: [Module(nil)]) == nil)
    }
}
