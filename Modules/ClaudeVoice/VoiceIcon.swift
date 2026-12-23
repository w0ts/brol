import AppKit

/// The Claude mark with sound waves (muted: struck through), from the submodule's asset catalog.
@MainActor
enum VoiceIcon {
    static func image(_ icon: VoiceStatus.Icon) -> NSImage {
        let source = NSImage(named: icon.muted ? "VoiceMuted" : "VoiceOn") ?? NSImage()
        source.isTemplate = true
        source.accessibilityDescription = icon.muted ? "Claude voice muted" : "Claude voice on"
        guard icon.red else { return source }
        // The menu bar draws a template image in its own color, so the red half of a flash is a plain copy.
        let red = NSImage(size: source.size, flipped: false) { rect in
            source.draw(in: rect)
            NSColor.systemRed.set()
            rect.fill(using: .sourceAtop)
            return true
        }
        red.isTemplate = false
        red.accessibilityDescription = source.accessibilityDescription
        return red
    }
}
