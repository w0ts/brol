import AppKit

/// The menu items, for the app and for Brol's module. The status line changes while the menu is open.
@MainActor
public final class MirrorMenu {
    private let engine: MirrorEngine
    private let page: CablePage?
    private var pageItems: [(CablePage.Tab, MenuAction)] = []
    private weak var status: NSMenuItem?
    private weak var toggle: MenuAction?
    private var codeQuestion: Question?
    /// The code was typed, and tg-mirror has not said yet what comes of it.
    private var isAnswered = false
    var isAskingForCode: Bool { codeQuestion != nil }
    /// In the tests no window appears.
    var present: (Question) -> Void = { $0.show() }

    /// `page`: the goggles' web page over USB. `nil`: not in this menu.
    init(_ engine: MirrorEngine, page: CablePage? = nil) {
        (self.engine, self.page) = (engine, page)
    }

    /// To be called on every change of the engine and of the page.
    public func update() {
        status?.title = engine.state.text
        toggle?.title = toggleTitle
        if let page { show(page) }
        if case .code(let name) = engine.state {
            askForCode(of: name)
        } else {
            // tg-mirror is gone or has gone on: nothing to answer any more
            codeQuestion?.close()
            (codeQuestion, isAnswered) = (nil, false)
        }
    }

    public func toggleMirror() {
        guard !engine.state.isRunning else { return engine.stop() }
        // the first time macOS shows its own question, and adds the app to its list
        if !engine.mayRecordScreen { CGRequestScreenCaptureAccess() }
        engine.start(screens: Self.screens)
    }

    public func items() -> [NSMenuItem] {
        engine.lookAgain()
        page?.lookAgain()
        let status = NSMenuItem(title: engine.state.text, action: nil, keyEquivalent: "")
        status.isEnabled = false
        let toggle = MenuAction(toggleTitle) { [weak self] in self?.toggleMirror() }
        (self.status, self.toggle) = (status, toggle)
        var all = [status]
        if !engine.mayRecordScreen {
            all.append(MenuAction("Screen Recording Permission…") { ScreenPermission.openSettings() })
        }
        all += [toggle, .separator(), submenu("Connection", connectionItems)]
        if Self.screens.count > 1 || engine.choices.screen != nil { all.append(submenu("Screen", screenItems)) }
        if engine.found.count > 1 || engine.choices.goggles != nil { all.append(submenu("Goggles", gogglesItems)) }
        all.append(MenuAction("Forget Paired Goggles…") { [weak self] in self?.askToForget() })
        if let page {
            pageItems = CablePage.Tab.allCases.map { tab in
                (tab, MenuAction(page.text(tab)) { [weak self] in self?.open(tab) })
            }
            show(page)
            all.append(.separator())
            all += pageItems.map(\.1)
        }
        return all
    }

    /// For the menu bar: clearly another one while the Mac's screen is visible in the goggles.
    public static func icon(for state: MirrorState) -> NSImage {
        let plain = NSImage(systemSymbolName: "eyeglasses", accessibilityDescription: state.text)
        guard state.isShowing else { return plain ?? NSImage() }
        let white = NSImage.SymbolConfiguration(paletteColors: [.white]).applying(.init(pointSize: 11, weight: .bold))
        let symbol = plain?.withSymbolConfiguration(white)
        let image = NSImage(size: NSSize(width: 26, height: 18), flipped: false) { rect in
            NSColor.systemRed.setFill()
            NSBezierPath(roundedRect: rect.insetBy(dx: 0, dy: 1), xRadius: 5, yRadius: 5).fill()
            if let symbol {
                let size = symbol.size
                symbol.draw(in: NSRect(x: rect.midX - size.width / 2, y: rect.midY - size.height / 2,
                                       width: size.width, height: size.height))
            }
            return true
        }
        image.accessibilityDescription = state.text
        return image
    }

    private func show(_ page: CablePage) {
        for (tab, item) in pageItems {
            item.title = page.text(tab)
            item.canRun = page.state == .ready
        }
    }

    /// In the browser.
    public func open(_ tab: CablePage.Tab) {
        guard let page else { return }
        Task {
            if let url = await page.whereItAnswers(tab).flatMap(URL.init) {
                NSWorkspace.shared.open(url)
            } else {
                present(Question(Self.pageOffNote()) { _ in })
            }
        }
    }

    static func pageOffNote() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Web page not available"
        alert.informativeText = "Required on goggles: Wi-Fi on, Web page on"
        return alert
    }

    private var toggleTitle: String { engine.state.isRunning ? "Stop Screen Mirroring" : "Start Screen Mirroring" }

    private static var screens: [Screen] {
        let key = NSDeviceDescriptionKey("NSScreenNumber")
        return NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[key] as? NSNumber,
                  let id = CGDisplayCreateUUIDFromDisplayID(number.uint32Value)?.takeRetainedValue(),
                  let text = CFUUIDCreateString(nil, id) as String?
            else { return nil }
            return Screen(number: number.uint32Value, id: text, name: screen.localizedName)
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
        Connection.allCases.map { way in
            MenuAction(way.title, isOn: way == engine.choices.connection) { [weak self] in
                self?.choose { $0.connection = way }
            }
        }
    }

    private var screenItems: [NSMenuItem] {
        let chosen = engine.choices.screen
        let main = MenuAction("Main Screen", isOn: chosen == nil) { [weak self] in self?.choose { $0.screen = nil } }
        return [main, .separator()] + Self.screens.map { screen in
            MenuAction(screen.name, isOn: screen.id == chosen) { [weak self] in
                self?.choose { $0.screen = screen.id }
            }
        }
    }

    private var gogglesItems: [NSMenuItem] {
        let chosen = engine.choices.goggles
        let names = Set(engine.found + [chosen].compactMap { $0 }).sorted()
        let any = MenuAction("Automatic", isOn: chosen == nil) { [weak self] in self?.choose { $0.goggles = nil } }
        return [any, .separator()] + names.map { name in
            MenuAction(name, isOn: name == chosen) { [weak self] in self?.choose(starts: true) { $0.goggles = name } }
        }
    }

    /// Takes effect at once: a running picture starts again. `starts`: also one that waits for this choice.
    private func choose(starts: Bool = false, _ change: (MirrorChoices) -> Void) {
        change(engine.choices)
        var waits = false
        if starts, case .several = engine.state { waits = true }
        guard engine.state.isRunning || waits else { return }
        engine.stop()
        engine.start(screens: Self.screens)
    }

    private func askForCode(of name: String) {
        guard codeQuestion == nil, !isAnswered else { return }
        let field = CodeQuestion.field()
        let question = Question(CodeQuestion.alert(name, field)) { [weak self] isFirst in
            guard let self else { return }
            (codeQuestion, isAnswered) = (nil, isFirst)
            engine.type(code: isFirst ? CodeQuestion.typed(field.stringValue) : nil)
        }
        codeQuestion = question
        present(question)
    }

    static func forgetQuestion() -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Forget paired goggles?"
        alert.informativeText = "New pairing code required for Wi-Fi"
        alert.addButton(withTitle: "Forget")
        alert.addButton(withTitle: "Cancel")
        return alert
    }

    private func askToForget() {
        present(Question(Self.forgetQuestion()) { [weak self] isFirst in
            if isFirst { self?.engine.forgetGoggles() }
        })
    }
}

/// A menu item that carries what it does.
@MainActor
final class MenuAction: NSMenuItem, NSMenuItemValidation {
    private let run: @MainActor () -> Void
    /// Grey otherwise.
    var canRun = true {
        didSet { isEnabled = canRun }
    }

    init(_ title: String, isOn: Bool = false, run: @escaping @MainActor () -> Void) {
        self.run = run
        super.init(title: title, action: #selector(act), keyEquivalent: "")
        target = self
        state = isOn ? .on : .off
    }

    @available(*, unavailable)
    required init(coder: NSCoder) { fatalError("not from a file") }

    /// The menu asks before it is shown.
    func validateMenuItem(_ item: NSMenuItem) -> Bool { canRun }

    @objc private func act() { run() }
}

public enum ScreenPermission {
    @MainActor
    public static func openSettings() {
        CGRequestScreenCaptureAccess()
        let page = "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture"
        if let url = URL(string: page) { NSWorkspace.shared.open(url) }
    }
}

@MainActor
enum CodeQuestion {
    static func alert(_ name: String, _ field: NSTextField) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Pairing code"
        alert.informativeText = "Goggles: “\(name)”. No code visible: wrong device, cancel"
        field.placeholderString = "Code"
        alert.accessoryView = field
        alert.addButton(withTitle: "Connect")
        alert.addButton(withTitle: "Cancel")
        alert.window.initialFirstResponder = field
        return alert
    }

    static func field() -> NSTextField { NSTextField(frame: NSRect(x: 0, y: 0, width: 200, height: 24)) }

    /// `nil`: nothing.
    static func typed(_ text: String) -> String? {
        let code = text.trimmingCharacters(in: .whitespaces)
        return code.isEmpty ? nil : code
    }
}

/// A window with an alert that does not stop the app: with `runModal` nothing of tg-mirror would arrive while it is open.
@MainActor
final class Question: NSObject {
    let alert: NSAlert
    private let answer: @MainActor (_ isFirst: Bool) -> Void
    /// As long as it is on the screen.
    private static var shown: Set<Question> = []
    private var isOver = false

    init(_ alert: NSAlert, answer: @escaping @MainActor (_ isFirst: Bool) -> Void) {
        (self.alert, self.answer) = (alert, answer)
        super.init()
        if alert.buttons.isEmpty { alert.addButton(withTitle: "OK") }
        for button in alert.buttons { (button.target, button.action) = (self, #selector(press)) }
    }

    func show() {
        Self.shown.insert(self)
        alert.layout()
        alert.window.level = .modalPanel
        alert.window.center()
        NSApp.activate()
        alert.window.makeKeyAndOrderFront(nil)
        if let first = alert.window.initialFirstResponder { alert.window.makeFirstResponder(first) }
    }

    /// Without an answer.
    func close() {
        isOver = true
        alert.window.orderOut(nil)
        Self.shown.remove(self)
    }

    @objc private func press(_ button: NSButton) {
        guard !isOver else { return }
        close()
        answer(button == alert.buttons.first)
    }
}
