import AppKit
import SwiftUI

/// A target to drag out of the pane and drop on a window.
struct CrosshairPicker: NSViewRepresentable {
    let picked: @MainActor (_ appPath: String, _ title: String) -> Void

    func makeNSView(context: Context) -> CrosshairView {
        CrosshairView(picked: picked)
    }

    func updateNSView(_ view: CrosshairView, context: Context) {}
}

final class CrosshairView: NSView {
    private let picked: @MainActor (String, String) -> Void

    init(picked: @escaping @MainActor (String, String) -> Void) {
        self.picked = picked
        super.init(frame: .zero)
        let image = NSImageView()
        image.image = NSImage(systemSymbolName: "scope", accessibilityDescription: "Drag onto a window")?
            .withSymbolConfiguration(.init(pointSize: 22, weight: .regular))
        image.translatesAutoresizingMaskIntoConstraints = false
        addSubview(image)
        NSLayoutConstraint.activate([
            image.centerXAnchor.constraint(equalTo: centerXAnchor), image.centerYAnchor.constraint(equalTo: centerYAnchor),
        ])
        toolTip = "Drag this target onto a window to exclude its app"
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override var intrinsicContentSize: NSSize { NSSize(width: 34, height: 34) }

    /// The image must not take the drag.
    override func hitTest(_ point: NSPoint) -> NSView? {
        super.hitTest(point) == nil ? nil : self
    }

    override func mouseDown(with event: NSEvent) {
        NSCursor.crosshair.push()
    }

    override func mouseUp(with event: NSEvent) {
        NSCursor.pop()
        guard let top = NSScreen.screens.first?.frame.maxY else { return }
        let location = NSEvent.mouseLocation
        let point = GesturePoint(x: location.x, y: top - location.y)
        // Let go over Preferences itself: the drag is called off.
        if NSWindow.windowNumber(at: location, belowWindowWithWindowNumber: 0) == window?.windowNumber { return }
        guard let pid = WindowLookup.process(at: point), let path = WindowLookup.appPath(of: pid) else {
            NSSound.beep()
            return
        }
        var title = ""
        if case .title(let text) = WindowLookup.title(at: point, of: pid) { title = text }
        picked(path, title)
    }

}
