import AppKit
import ApplicationServices

/// Which app and window are under the pointer, quickly enough to ask while a click waits.
@MainActor
enum WindowLookup {
    /// The most an app may take to answer about its window.
    private static let timeout: Float = 0.08

    static func process(at point: GesturePoint) -> pid_t? {
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        let list = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] ?? []
        return ScreenWindow.owner(at: point, in: list.compactMap(window), ignoring: getpid())
    }

    static func appPath(of pid: pid_t) -> String? {
        NSRunningApplication(processIdentifier: pid)?.bundleURL?.path
    }

    static func title(at point: GesturePoint, of pid: pid_t) -> WindowTitle {
        let app = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(app, timeout)
        var hit: AXUIElement?
        let found = AXUIElementCopyElementAtPosition(app, Float(point.x), Float(point.y), &hit)
        guard found == .success, let element = hit else { return found == .cannotComplete ? .timedOut : .none }
        AXUIElementSetMessagingTimeout(element, timeout)
        var value: CFTypeRef?
        let asked = AXUIElementCopyAttributeValue(element, kAXWindowAttribute as CFString, &value)
        // The element may be the window itself.
        var window = element
        if asked == .success, let value, CFGetTypeID(value) == AXUIElementGetTypeID() {
            window = unsafeDowncast(value, to: AXUIElement.self)
        } else if asked == .cannotComplete {
            return .timedOut
        }
        AXUIElementSetMessagingTimeout(window, timeout)
        var title: CFTypeRef?
        let read = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &title)
        if read == .cannotComplete { return .timedOut }
        return (title as? String).map(WindowTitle.title) ?? .none
    }

    private static func window(_ info: [String: Any]) -> ScreenWindow? {
        guard let pid = info[kCGWindowOwnerPID as String] as? Int32,
              let layer = info[kCGWindowLayer as String] as? Int,
              let bounds = info[kCGWindowBounds as String] as? NSDictionary,
              let frame = CGRect(dictionaryRepresentation: bounds)
        else { return nil }
        return ScreenWindow(
            pid: pid, layer: layer, alpha: info[kCGWindowAlpha as String] as? Double ?? 1,
            x: frame.minX, y: frame.minY, width: frame.width, height: frame.height
        )
    }
}
