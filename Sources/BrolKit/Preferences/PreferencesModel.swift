import AppKit
import Observation

/// What the Preferences window asks the shell to do.
@MainActor
public protocol PreferencesHost: AnyObject {
    var modules: [any BrolModule] { get }
    var opensAtLogin: Bool { get }
    var checksForUpdates: Bool { get }
    func snapshot(of module: any BrolModule) -> ModuleSnapshot
    /// The same path as the menu's: it asks to quit a standalone app first.
    func setModule(_ id: String, enabled: Bool)
    func toggleOpenAtLogin()
    func toggleUpdateCheck()
}

/// What the window shows. The shell calls `refresh` whenever something may have changed.
@MainActor
@Observable
public final class PreferencesModel {
    @ObservationIgnored private weak var host: (any PreferencesHost)?
    public private(set) var modules: [ModuleSnapshot] = []
    public private(set) var opensAtLogin = false
    public private(set) var checksForUpdates = false
    public private(set) var granted: Set<ModulePermission> = []
    public var selection: PaneID = .general {
        didSet { if selection != oldValue { onChange() } }
    }
    @ObservationIgnored var onChange: () -> Void = {}

    public init(host: any PreferencesHost) {
        self.host = host
        refresh()
    }

    public var selected: ModuleSnapshot? {
        guard case .module(let id) = selection else { return nil }
        return modules.first { $0.id == id }
    }

    var contentKey: PaneContentKey { PaneContentKey(pane: selection, modules: modules) }

    public func refresh() {
        guard let host else { return }
        let next = host.modules.map(host.snapshot)
        let allowed = Set(next.flatMap(\.permissions).filter(\.isGranted))
        let login = host.opensAtLogin
        // Only real changes, so that the panes are not redrawn every two seconds for nothing.
        if allowed != granted { granted = allowed }
        if login != opensAtLogin { opensAtLogin = login }
        if host.checksForUpdates != checksForUpdates { checksForUpdates = host.checksForUpdates }
        if next != modules { modules = next }
        onChange()
    }

    func setModule(_ id: String, enabled: Bool) {
        host?.setModule(id, enabled: enabled)
        refresh()
    }

    func toggleOpenAtLogin() {
        host?.toggleOpenAtLogin()
        refresh()
    }

    func toggleUpdateCheck() {
        host?.toggleUpdateCheck()
        refresh()
    }

    func makeSettings(for id: String) -> NSViewController? {
        host?.modules.first { $0.id == id }?.makeSettingsViewController()
    }
}
