import AppKit
import SwiftUI

enum PanelPlace {
    static let gap: CGFloat = 6

    /// Under the menu bar item, whole on the screen. `screen` leaves out the menu bar.
    static func main(height: CGFloat, width: CGFloat, item: CGRect, screen: CGRect) -> CGRect {
        let top = min(item.minY, screen.maxY)
        let height = min(height, top - screen.minY)
        let x = max(screen.minX, min(item.midX - width / 2, screen.maxX - width))
        return CGRect(x: x, y: top - height, width: width, height: height)
    }

    /// Left of the main panel, or right of it when there is no room; level with the card, but whole on the screen.
    static func side(height: CGFloat, width: CGFloat, card: CGRect, panel: CGRect, screen: CGRect) -> CGRect {
        let height = min(height, screen.height)
        let left = panel.minX - gap - width
        let x = left >= screen.minX ? left : min(panel.maxX + gap, screen.maxX - width)
        let y = max(screen.minY, min(card.maxY, screen.maxY) - height)
        return CGRect(x: x, y: y, width: width, height: height)
    }
}

/// A rounded window as high as its content, which scrolls when the screen is too low for it. It never takes the
/// keyboard. Not a popover: macOS moved that above the screen's top edge when its content changed.
@MainActor
final class GlassPanel<Content: View> {
    private static var radius: CGFloat { 12 }
    let window: NSPanel
    private let scroll = NSScrollView()
    private let host: FirstClickView<Content>

    init(_ content: Content) {
        window = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        host = FirstClickView(rootView: content)
        window.isReleasedWhenClosed = false
        window.level = .popUpMenu
        window.isOpaque = false
        window.backgroundColor = .clear
        window.hasShadow = true
        window.animationBehavior = .none
        window.collectionBehavior = [.transient, .ignoresCycle, .fullScreenAuxiliary]
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.state = .active
        glass.wantsLayer = true
        glass.layer?.cornerRadius = Self.radius
        glass.layer?.masksToBounds = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.scrollerStyle = .overlay
        scroll.verticalScrollElasticity = .none
        scroll.documentView = host
        scroll.autoresizingMask = [.width, .height]
        glass.addSubview(scroll)
        window.contentView = glass
        scroll.frame = glass.bounds
    }

    /// Puts the window where `frame` says for the height of the content as it is now.
    func fit(_ frame: (CGFloat) -> CGRect) {
        host.layoutSubtreeIfNeeded()
        let height = host.fittingSize.height
        let place = frame(height)
        host.frame = CGRect(x: 0, y: 0, width: place.width, height: height)
        if place != window.frame { window.setFrame(place, display: true) }
    }

    func show() {
        host.scroll(.zero)
        window.orderFront(nil)
    }

    func close() { window.orderOut(nil) }
}

/// The panels never become key, and their buttons should not need a first click for that.
private final class FirstClickView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}
