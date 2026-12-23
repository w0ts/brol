import AppKit

/// The menu bar image for each state. A live mic keeps the shell's own icon.
@MainActor
enum MuteIcon {
    static func image(for status: MicStatus) -> NSImage? {
        switch status {
        case .live: nil
        case .muted, .mutedElsewhere: symbol("mic.slash.fill", .systemRed, "Microphone muted")
        case .talking: symbol("mic.fill", .systemOrange, "Microphone open while the keys are held")
        case .partlyMuted: symbol("exclamationmark.triangle.fill", .systemYellow, "Microphone only partly muted")
        }
    }

    private static func symbol(_ name: String, _ color: NSColor, _ description: String) -> NSImage? {
        let image = NSImage(systemSymbolName: name, accessibilityDescription: description)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(paletteColors: [color]))
        // A template image would be drawn in the menu bar's own color.
        image?.isTemplate = false
        return image
    }
}
