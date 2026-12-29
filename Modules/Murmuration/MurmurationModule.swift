import AppKit
import BrolKit

/// This Mac's screen in the goggles, with the program of the Goggles Mirror app.
public final class MurmurationModule: BrolModule {
    public let id = "Murmuration"
    public let title = "Murmuration Screen Mirroring"
    public let permissions: [ModulePermission] = [.screenRecording]
    public var onChange: () -> Void = {}
    public let symbol = "eyeglasses"
    public let summary = "Mirrors this Mac's screen to your goggles, over USB or Wi-Fi."

    private let defaults: UserDefaults
    let settings: MurmurationSettings
    private var mirror: MurmurationMirror?
    private weak var statusItem: NSMenuItem?
    private weak var toggleItem: NSMenuItem?
    private var isAskingForCode = false

    /// nil without the Goggles Mirror app: the module is then not in Brol at all.
    public convenience init?() {
        guard MurmurationApp.find() != nil else { return nil }
        self.init(defaults: .standard)
    }

    init(defaults: UserDefaults) {
        self.defaults = defaults
        settings = MurmurationSettings(MurmurationChoices.load(from: defaults))
    }

    /// Nothing is shown yet: that takes a click in the menu.
    public func start() throws {
        guard mirror == nil else { return }
        guard let app = MurmurationApp.find() else {
            throw MurmurationApp.Failure(errorDescription: "\(MurmurationApp.name) app not installed")
        }
        try app.verify()
        let mirror = MurmurationMirror(app.program, verify: app.verify)
        mirror.onChange = { [weak self] in self?.mirrorChanged() }
        self.mirror = mirror
        settings.canForget = true
    }

    public func stop() {
        mirror?.stop()
        mirror = nil
        settings.canForget = false
        onChange()
    }

    /// A red icon as long as the Mac's screen is visible in the goggles.
    public var statusImage: NSImage? {
        guard let state = mirror?.state, state.isShowing else { return nil }
        let red = NSImage.SymbolConfiguration(paletteColors: [.systemRed])
        return NSImage(systemSymbolName: symbol, accessibilityDescription: state.text)?.withSymbolConfiguration(red)
    }

    public var isStatusUrgent: Bool { mirror?.state.isShowing == true }

    public func menuItems() -> [NSMenuItem] {
        guard let mirror else { return [] }
        let status = ActionItem.note(mirror.state.text)
        let toggle = ActionItem(toggleTitle) { [weak self] in self?.toggleMirror() }
        (statusItem, toggleItem) = (status, toggle)
        var items = [status, toggle, NSMenuItem.separator(), submenu("Connection", connectionItems)]
        if Self.screens.count > 1 || choices.screen != nil { items.append(submenu("Screen", screenItems)) }
        if mirror.found.count > 1 || choices.goggles != nil { items.append(submenu("Goggles", gogglesItems)) }
        return items
    }

    public func canEditSettings(whileRunning running: Bool) -> Bool { true }

    public func makeSettingsViewController() -> NSViewController? {
        SettingsControllers.hosting(MurmurationSettingsView(module: self))
    }

    // MARK: - For the menu and the settings pane

    var choices: MurmurationChoices { settings.choices }

    /// Takes effect at once: a running picture starts again, and one that waits for the choice of goggles starts.
    func choose(_ next: MurmurationChoices) {
        keep(next)
        guard let mirror else { return }
        var waits = false
        if next.goggles != nil, case .several = mirror.state { waits = true }
        guard mirror.state.isRunning || waits else { return }
        mirror.stop()
        mirror.start(next, screens: Self.screens)
    }

    func forgetGoggles() {
        guard let mirror else { return }
        keep(MurmurationChoices(connection: choices.connection, screen: choices.screen))
        mirror.forgetGoggles()
    }

    private func keep(_ next: MurmurationChoices) {
        next.save(to: defaults)
        settings.choices = next
    }

    static var screens: [MurmurationScreen] {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[key] as? NSNumber,
                  let uuid = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                  let id = CFUUIDCreateString(nil, uuid) as String?
            else { return nil }
            return MurmurationScreen(number: number.uint32Value, id: id, name: screen.localizedName)
        }
    }

    // MARK: - Private

    private var toggleTitle: String {
        mirror?.state.isRunning == true ? "Stop Screen Mirroring" : "Start Screen Mirroring"
    }

    private func toggleMirror() {
        guard let mirror else { return }
        guard !mirror.state.isRunning else { return mirror.stop() }
        guard ModulePermission.screenRecording.isGranted else {
            Task { await ModulePermission.screenRecording.request() }
            return
        }
        mirror.start(choices, screens: Self.screens)
    }

    private func mirrorChanged() {
        statusItem?.title = mirror?.state.text ?? ""
        toggleItem?.title = toggleTitle
        if case .code(let name) = mirror?.state { askForCode(of: name) }
        onChange()
    }

    private func askForCode(of name: String) {
        guard !isAskingForCode else { return }
        isAskingForCode = true
        // Not within the change that is being told.
        Task {
            mirror?.type(code: MurmurationCodeQuestion.ask(name))
            isAskingForCode = false
        }
    }

    private func submenu(_ title: String, _ items: [NSMenuItem]) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        let menu = NSMenu(title: title)
        menu.items = items
        item.submenu = menu
        return item
    }

    private var connectionItems: [NSMenuItem] {
        MurmurationConnection.allCases.map { way in
            ActionItem(way.title, state: way == choices.connection) { [weak self] in
                guard let self else { return }
                choose(MurmurationChoices(connection: way, screen: choices.screen, goggles: choices.goggles))
            }
        }
    }

    private var gogglesItems: [NSMenuItem] {
        let chosen = choices.goggles
        let names = Set((mirror?.found ?? []) + [chosen].compactMap { $0 }).sorted()
        let all: [(title: String, name: String?)] = [("Automatic", nil)] + names.map { ($0, $0) }
        return all.map { goggles in
            ActionItem(goggles.title, state: goggles.name == chosen) { [weak self] in
                guard let self else { return }
                choose(MurmurationChoices(connection: choices.connection, screen: choices.screen, goggles: goggles.name))
            }
        }
    }

    private var screenItems: [NSMenuItem] {
        let all: [(name: String, id: String?)] = [("Main Screen", nil)] + Self.screens.map { ($0.name, $0.id) }
        return all.map { screen in
            ActionItem(screen.name, state: screen.id == choices.screen) { [weak self] in
                guard let self else { return }
                choose(MurmurationChoices(connection: choices.connection, screen: screen.id, goggles: choices.goggles))
            }
        }
    }
}

@MainActor
private enum MurmurationCodeQuestion {
    /// nil: cancelled.
    static func ask(_ name: String) -> String? {
        let alert = NSAlert()
        alert.messageText = "Pairing code"
        alert.informativeText = "Goggles: “\(name)”. No code visible: wrong device, cancel"
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24))
        field.placeholderString = "Code"
        alert.accessoryView = field
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let code = field.stringValue.trimmingCharacters(in: .whitespaces)
        return code.isEmpty ? nil : code
    }
}
