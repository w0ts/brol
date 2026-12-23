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

    @objc private func run() {
        handler()
    }
}
