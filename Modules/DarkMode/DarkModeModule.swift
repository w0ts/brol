import AppKit
import BrolKit
import SwiftUI

/// One shortcut that goes from Light to Dark to Auto, in place of Nightfall, which has no Auto.
@MainActor
public final class DarkModeModule: BrolModule {
    public let id = "DarkMode"
    public let title = "Dark Mode"
    public let standaloneApps = [StandaloneApp(bundleID: "net.ryanthomson.Nightfall", name: "Nightfall")]
    public var onChange: () -> Void = {}
    public let symbol = "circle.lefthalf.filled"
    public let summary = "One shortcut to go from Light to Dark to Auto."

    /// ⌃⌥⌘T, as Nightfall.
    static let shortcut = HotKeySpec(keyCode: 17, modifiers: HotKeySpec.control | HotKeySpec.option | HotKeySpec.command)

    private let hotKeys = HotKeys()
    private let label = ModeLabel()
    private var appearance: SystemAppearance?

    public init() {}

    public func start() throws {
        guard let appearance = SystemAppearance() else { throw DarkModeError.notOnThisMacOS }
        try hotKeys.register(Self.shortcut) { [weak self] pressed, _ in
            if pressed { self?.goToNext() }
        }
        self.appearance = appearance
    }

    public func stop() {
        hotKeys.unregister()
        label.hide()
        appearance = nil
    }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.hosting(DarkModeSettingsView(module: self))
    }

    /// nil while the module is off.
    var mode: AppearanceMode? { appearance?.mode }

    func set(_ mode: AppearanceMode) { appearance?.set(mode) }

    private func goToNext() {
        guard let next = mode?.next else { return }
        set(next)
        label.show(next)
    }
}

enum DarkModeError: LocalizedError {
    case notOnThisMacOS

    var errorDescription: String? { "this macOS does not let Brol switch the appearance" }
}

struct DarkModeSettingsView: View {
    let module: DarkModeModule

    var body: some View {
        // Also changed by the shortcut and in System Settings.
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            Form {
                LabeledContent("Next mode", value: DarkModeModule.shortcut.label)
                if let mode = module.mode {
                    Picker("Appearance", selection: Binding(get: { mode }, set: module.set)) {
                        ForEach(AppearanceMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
        }
    }
}
