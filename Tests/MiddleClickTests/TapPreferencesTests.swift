import Synchronization
import Testing
@testable import MiddleClick

struct TapPreferencesTests {
    @Test func nothingStoredGivesTheDefaults() {
        #expect(TapPreferences.settings(duration: nil, travel: nil) == TapSettings())
    }

    @Test func storedValuesAreUsedWithinTheirRange() {
        let settings = TapPreferences.settings(duration: 0.45, travel: 0.1)

        #expect(settings.maxDuration == 0.45)
        #expect(settings.maxTravel == 0.1)
        #expect(settings.fingers == 3)
    }

    @Test func nonsenseIsBroughtBackIntoRange() {
        let settings = TapPreferences.settings(duration: 60, travel: -1)

        #expect(settings.maxDuration == TapPreferences.durations.upperBound)
        #expect(settings.maxTravel == TapPreferences.travels.lowerBound)
        #expect(TapPreferences.settings(duration: .nan, travel: nil).maxDuration == 0.15)
    }

    @Test func theRouterUsesTheThresholdsItWasGiven() {
        let router = FrameRouter()
        let taps = TapCount()
        let three = (1...3).map { Finger(id: $0, x: 0.2 * Double($0), y: 0.5) }
        router.listen({ _ in taps.add() }, settings: TapPreferences.settings(duration: 0.5, travel: nil))

        router.receive(device: 1, fingers: three, at: 1.0)
        router.receive(device: 1, fingers: [], at: 1.45)

        #expect(taps.value == 1)
    }
}

private final class TapCount: Sendable {
    private let count = Mutex(0)
    var value: Int { count.withLock { $0 } }
    func add() { count.withLock { $0 += 1 } }
}
