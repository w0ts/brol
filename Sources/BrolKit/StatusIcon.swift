import AppKit

/// Which running module's icon takes the place of Brol's own.
@MainActor
public enum StatusIcon {
    /// An urgent one first, otherwise the first that has something to show. nil: Brol's own icon.
    public static func image(of running: [any BrolModule]) -> NSImage? {
        let showing = running.filter { $0.statusImage != nil }
        return (showing.first(where: \.isStatusUrgent) ?? showing.first)?.statusImage
    }
}
