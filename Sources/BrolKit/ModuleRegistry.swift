import Foundation

/// Which modules are on, and why one that should be on is not running.
@MainActor
public final class ModuleRegistry {
    public let modules: [any BrolModule]
    public private(set) var failures: [String: String] = [:]
    private var running: Set<String> = []
    private let defaults: UserDefaults

    public init(modules: [any BrolModule], defaults: UserDefaults = .standard) {
        self.modules = modules
        self.defaults = defaults
    }

    /// Modules start off: switching one on is a choice, as its standalone app may still be running.
    public func isEnabled(_ module: any BrolModule) -> Bool {
        defaults.bool(forKey: key(module))
    }

    public func isRunning(_ module: any BrolModule) -> Bool {
        running.contains(module.id)
    }

    public func startEnabled() {
        for module in modules where isEnabled(module) { start(module) }
    }

    public func setEnabled(_ module: any BrolModule, _ enabled: Bool) {
        defaults.set(enabled, forKey: key(module))
        if enabled { start(module) } else { stop(module) }
    }

    public func stopAll() {
        for module in modules { stop(module) }
    }

    private func start(_ module: any BrolModule) {
        guard !running.contains(module.id) else { return }
        do {
            try module.start()
            running.insert(module.id)
            failures[module.id] = nil
        } catch {
            failures[module.id] = error.localizedDescription
        }
    }

    private func stop(_ module: any BrolModule) {
        failures[module.id] = nil
        guard running.remove(module.id) != nil else { return }
        module.stop()
    }

    private func key(_ module: any BrolModule) -> String {
        "module.\(module.id).enabled"
    }
}
