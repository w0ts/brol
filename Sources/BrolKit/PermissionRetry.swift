/// Modules that failed to start while a permission was missing, to be started again once it is granted.
public struct PermissionRetry {
    private var waiting: [String: [ModulePermission]] = [:]

    public init() {}

    public var isEmpty: Bool { waiting.isEmpty }

    /// A failure with every permission in place has another cause, so it is not retried.
    public mutating func failed(
        _ id: String, needing permissions: [ModulePermission], isGranted: (ModulePermission) -> Bool
    ) {
        guard !permissions.allSatisfy(isGranted) else { return }
        waiting[id] = permissions
    }

    /// The modules whose permissions are all granted now. Each is handed out once.
    public mutating func ready(isGranted: (ModulePermission) -> Bool) -> [String] {
        let ids = waiting.filter { $0.value.allSatisfy(isGranted) }.keys.sorted()
        for id in ids { waiting[id] = nil }
        return ids
    }
}
