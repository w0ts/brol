/// What the Preferences window shows of one module, taken at one moment.
public struct ModuleSnapshot: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let symbol: String
    public let summary: String
    public let permissions: [ModulePermission]
    public let isEnabled: Bool
    public let isRunning: Bool
    /// A switch is in progress (the question about a standalone app may be open).
    public let isPending: Bool
    public let failure: String?
    public let canEdit: Bool

    public init(
        id: String, title: String, symbol: String = "", summary: String = "",
        permissions: [ModulePermission] = [], isEnabled: Bool, isRunning: Bool,
        isPending: Bool = false, failure: String? = nil, canEdit: Bool
    ) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.summary = summary
        self.permissions = permissions
        self.isEnabled = isEnabled
        self.isRunning = isRunning
        self.isPending = isPending
        self.failure = failure
        self.canEdit = canEdit
    }

    public var status: String {
        if isPending { return "Switching…" }
        if let failure { return "Could not start: \(failure)" }
        if isRunning { return "On" }
        return "Off"
    }

    /// A module that is on but not running failed to start: it can be tried again.
    public var canRetry: Bool { isEnabled && !isRunning && !isPending && failure != nil }

    /// Shown where the settings would be, when they cannot be edited.
    public var unavailableNote: String? {
        guard !canEdit, !isPending else { return nil }
        return isRunning ? "These settings are not available right now." : "Switch \(title) on to edit its settings."
    }
}
