import Synchronization
import Testing
@testable import MiddleClick

private final class Count: Sendable {
    let value = Mutex(0)
}

struct FrameRouterTests {
    private let three = [Finger(id: 1, x: 0.3, y: 0.5), Finger(id: 2, x: 0.4, y: 0.5), Finger(id: 3, x: 0.5, y: 0.5)]

    private func listening() -> (FrameRouter, Count) {
        let router = FrameRouter()
        let count = Count()
        router.listen { _ in count.value.withLock { $0 += 1 } }
        return (router, count)
    }

    @Test func eachTrackpadIsFollowedOnItsOwn() {
        let (router, count) = listening()
        router.receive(device: 1, fingers: three, at: 1.0)
        router.receive(device: 2, fingers: [], at: 1.05)
        router.receive(device: 1, fingers: [], at: 1.1)
        #expect(count.value.withLock { $0 } == 1)
    }

    @Test func nothingIsReportedOnceItStopsListening() {
        let (router, count) = listening()
        router.receive(device: 1, fingers: three, at: 1.0)
        router.listen(nil)
        router.receive(device: 1, fingers: [], at: 1.1)
        #expect(count.value.withLock { $0 } == 0)
    }

    @Test func anUnreadableFrameDropsTheTouch() {
        let (router, count) = listening()
        router.receive(device: 1, fingers: three, at: 1.0)
        router.receive(device: 1, fingers: nil, at: 1.05)
        router.receive(device: 1, fingers: [], at: 1.1)
        #expect(count.value.withLock { $0 } == 0)
    }
}
