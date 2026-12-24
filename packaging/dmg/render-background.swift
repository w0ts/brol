// Draws the disk image window's background: what to do, over the app and the Licences
// folder. Same look as Caps Canaveral's.
// Usage: swift packaging/dmg/render-background.swift <out-dir>   writes background.png and background@2x.png
// Layout matches make-dmg.sh: a 660 x 500 point image, icons centred at (330, 196) and (330, 390).
import AppKit

let args = CommandLine.arguments
guard args.count == 2 else {
    FileHandle.standardError.write("usage: render-background.swift <out-dir>\n".data(using: .utf8)!)
    exit(2)
}
let outDir = URL(fileURLWithPath: args[1], isDirectory: true)
let width = 660.0
let height = 500.0

func render(scale: Int) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil, pixelsWide: Int(width) * scale, pixelsHigh: Int(height) * scale,
        bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
        bytesPerRow: 0, bitsPerPixel: 0
    )!
    rep.size = NSSize(width: width, height: height)
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)

    NSGradient(colors: [NSColor(white: 0.985, alpha: 1), NSColor(white: 0.93, alpha: 1)])!
        .draw(in: NSRect(x: 0, y: 0, width: width, height: height), angle: -90)

    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    let title: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 20, weight: .semibold),
        .foregroundColor: NSColor(white: 0.15, alpha: 1),
        .paragraphStyle: paragraph,
    ]
    let hint: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13),
        .foregroundColor: NSColor(white: 0.40, alpha: 1),
        .paragraphStyle: paragraph,
    ]
    NSAttributedString(string: "Brol", attributes: title)
        .draw(in: NSRect(x: 0, y: height - 62, width: width, height: 28))
    NSAttributedString(string: "Double-click Brol to install or update it.", attributes: hint)
        .draw(in: NSRect(x: 0, y: height - 88, width: width, height: 20))

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

try FileManager.default.createDirectory(at: outDir, withIntermediateDirectories: true)
try render(scale: 1).write(to: outDir.appendingPathComponent("background.png"))
try render(scale: 2).write(to: outDir.appendingPathComponent("background@2x.png"))
print("wrote \(outDir.path)/background.png and background@2x.png")
