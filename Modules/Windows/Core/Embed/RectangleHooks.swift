import Foundation

/// An event monitor whose hooks can be taken down and put back.
protocol HookOwner: AnyObject {
    func start()
    func removeHooks()
}

extension PassiveEventMonitor: HookOwner {}
extension ActiveEventMonitor: HookOwner {}

/// Every monitor Rectangle wants running. While suspended none holds a monitor or an event tap;
/// resuming starts the ones still wanted.
enum RectangleHooks {
    private static let owners = NSHashTable<AnyObject>.weakObjects()

    static func wants(_ owner: any HookOwner) -> Bool {
        owners.add(owner)
        return !RectangleHost.isSuspended
    }

    static func drops(_ owner: any HookOwner) {
        owners.remove(owner)
        owner.removeHooks()
    }

    static func suspend() {
        wanted.forEach { $0.removeHooks() }
    }

    static func resume() {
        wanted.forEach { $0.start() }
    }

    static var wanted: [any HookOwner] {
        owners.allObjects.compactMap { $0 as? any HookOwner }
    }
}
