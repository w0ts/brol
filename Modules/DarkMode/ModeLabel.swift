import AppKit
import SwiftUI

/// Names the new mode for a moment: Auto looks the same as Light by day and as Dark by night.
@MainActor
final class ModeLabel {
    private static let duration = Duration.seconds(1)
    private var window: NSWindow?
    private var hiding: Task<Void, Never>?

    func show(_ mode: AppearanceMode) {
        hide()
        guard let screen = NSScreen.main else { return }
        let view = NSHostingView(rootView: ModeView(mode: mode))
        let size = view.fittingSize, room = screen.visibleFrame
        let frame = NSRect(x: room.midX - size.width / 2, y: room.minY + room.height * 0.15, width: size.width, height: size.height)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isOpaque = false
        window.backgroundColor = .clear
        window.ignoresMouseEvents = true
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        window.contentView = view
        window.orderFrontRegardless()
        self.window = window
        hiding = Task { [weak self] in
            do { try await Task.sleep(for: Self.duration) } catch { return }
            self?.hide()
        }
    }

    func hide() {
        hiding?.cancel()
        hiding = nil
        window?.orderOut(nil)
        window = nil
    }
}

private struct ModeView: View {
    let mode: AppearanceMode

    var body: some View {
        Label(mode.rawValue, systemImage: mode.symbol)
            .font(.system(size: 20, weight: .medium))
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            .background(.regularMaterial, in: .capsule)
            .fixedSize()
    }
}
