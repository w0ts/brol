import AppKit
import Testing
@testable import BrolKit

@MainActor
private final class FakeModule: BrolModule {
    struct Refused: LocalizedError {
        var errorDescription: String? { "refused" }
    }

    let id = "fake"
    let title = "Fake"
    var onChange: () -> Void = {}
    var fails = false
    var starts = 0
    var stops = 0

    func start() throws {
        if fails { throw Refused() }
        starts += 1
    }

    func stop() { stops += 1 }
    func menuItems() -> [NSMenuItem] { [] }
}

@MainActor
struct ModuleRegistryTests {
    private let defaults = UserDefaults(suiteName: "brol.tests.\(UUID().uuidString)")!

    @Test func aModuleIsOffUntilSwitchedOn() {
        let module = FakeModule()
        let registry = ModuleRegistry(modules: [module], defaults: defaults)
        registry.startEnabled()
        #expect(module.starts == 0)
    }

    @Test func switchingOnStartsOnceAndOffStops() {
        let module = FakeModule()
        let registry = ModuleRegistry(modules: [module], defaults: defaults)
        registry.setEnabled(module, true)
        registry.setEnabled(module, true)
        registry.setEnabled(module, false)
        #expect(module.starts == 1)
        #expect(module.stops == 1)
    }

    @Test func aFailedStartIsReportedAndNotStopped() {
        let module = FakeModule()
        module.fails = true
        let registry = ModuleRegistry(modules: [module], defaults: defaults)
        registry.setEnabled(module, true)
        registry.stopAll()
        #expect(!registry.isRunning(module))
        #expect(module.stops == 0)
    }
}
