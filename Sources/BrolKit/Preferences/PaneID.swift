/// A row of the Preferences sidebar.
public enum PaneID: Hashable, Sendable {
    case general
    case module(String)
}

/// What decides whether a pane's content has to be built again.
public struct PaneContentKey: Equatable, Sendable {
    public let pane: PaneID
    public let canEdit: Bool

    public init(pane: PaneID, modules: [ModuleSnapshot]) {
        self.pane = pane
        switch pane {
        case .general:
            canEdit = true
        case .module(let id):
            canEdit = modules.first { $0.id == id }.map { $0.canEdit && !$0.isPending } ?? false
        }
    }
}
