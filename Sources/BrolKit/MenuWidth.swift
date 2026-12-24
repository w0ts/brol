import AppKit

/// An open menu keeps the title width it was opened with: a longer title that a tab brings in later is cut in the
/// middle. So the width of the widest title of all tabs is reserved when the menu opens.
@MainActor
public enum MenuWidth {
    /// Room for what a title may share its line with: a checkmark, and per level its indentation.
    private static let checkmark: CGFloat = 24
    private static let indentation: CGFloat = 12

    public static func widest(of items: [NSMenuItem]) -> CGFloat {
        items.filter { $0.view == nil }.map { item in
            width(of: item.title) + checkmark + CGFloat(item.indentationLevel) * indentation
        }.max() ?? 0
    }

    /// `title` with invisible space after it, at least `width` wide.
    public static func reserving(_ width: CGFloat, after title: String) -> NSAttributedString {
        let missing = max(0, width - self.width(of: title))
        let text = NSMutableAttributedString(string: title, attributes: [.font: font])
        text.append(NSAttributedString(string: "\u{00A0}", attributes: [.font: font, .kern: missing]))
        return text
    }

    private static let longestLine = 32

    /// Broken between words, with the lines after the first indented.
    static func wrapped(_ text: String) -> String {
        text.split(separator: " ").reduce(into: [String]()) { lines, word in
            if let last = lines.last, last.count + word.count < longestLine {
                lines[lines.count - 1] = "\(last) \(word)"
            } else {
                lines.append(lines.isEmpty ? String(word) : "     \(word)")
            }
        }
        .joined(separator: "\n")
    }

    private static var font: NSFont { .menuFont(ofSize: 0) }

    private static func width(of title: String) -> CGFloat {
        NSAttributedString(string: title, attributes: [.font: font]).size().width
    }
}
