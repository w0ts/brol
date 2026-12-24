import AppKit

/// A menu item that runs a closure, so a module's menu needs no `@objc` target of its own.
@MainActor
public final class ActionItem: NSMenuItem {
    private let handler: @MainActor () -> Void

    public init(_ title: String, key: String = "", state: Bool = false, handler: @escaping @MainActor () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(run), keyEquivalent: key)
        target = self
        self.state = state ? .on : .off
    }

    @available(*, unavailable)
    public required init(coder: NSCoder) { fatalError("init(coder:) is not used") }

    /// A line of text that cannot be clicked.
    public static func note(_ title: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        return item
    }

    /// The same for text of any length: it goes on over more lines instead of widening the menu.
    public static func wrappedNote(_ text: String) -> NSMenuItem {
        wrap(note(MenuWidth.wrapped(text)))
    }

    /// A clickable line of any length.
    public static func wrapped(_ text: String, handler: @escaping @MainActor () -> Void) -> NSMenuItem {
        wrap(ActionItem(MenuWidth.wrapped(text), handler: handler))
    }

    private static func wrap(_ item: NSMenuItem) -> NSMenuItem {
        // Only an attributed title is drawn on several lines.
        item.attributedTitle = NSAttributedString(string: item.title, attributes: [.font: NSFont.menuFont(ofSize: 0)])
        return item
    }

    @objc private func run() {
        handler()
    }
}
