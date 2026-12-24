import AppKit
import BrolKit

/// The module icons at the top of the menu, in one or two rows. Picking one keeps the menu open.
@MainActor
final class ModuleTabsView: NSView {
    private static let tabWidth: CGFloat = 42
    private static let inset: CGFloat = 10
    private static let margin: CGFloat = 4
    private static let rowHeight: CGFloat = 28

    private let rows: [(ids: [String], control: NSSegmentedControl)]
    private let onSelect: (String) -> Void

    init(modules: [any BrolModule], selected: String, onSelect: @escaping (String) -> Void) {
        rows = MenuTabs.rows(modules).map { ($0.map(\.id), Self.control(for: $0, selected: selected)) }
        self.onSelect = onSelect
        let step = Self.rowHeight + Self.margin
        let width = CGFloat(rows.map(\.ids.count).max() ?? 0) * Self.tabWidth + 2 * Self.inset
        let height = CGFloat(rows.count) * step + Self.margin
        super.init(frame: NSRect(x: 0, y: 0, width: width, height: height))
        for (index, row) in rows.enumerated() {
            row.control.target = self
            row.control.action = #selector(pick(_:))
            row.control.frame = NSRect(
                x: Self.inset, y: height - CGFloat(index + 1) * step,
                width: width - 2 * Self.inset, height: Self.rowHeight
            )
            row.control.autoresizingMask = [.width]
            addSubview(row.control)
        }
        autoresizingMask = [.width]
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not loaded from a nib") }

    private static func control(for modules: [any BrolModule], selected: String) -> NSSegmentedControl {
        let images = modules.map { module in
            NSImage(systemSymbolName: module.symbol, accessibilityDescription: module.title) ?? NSImage()
        }
        let control = NSSegmentedControl(images: images, trackingMode: .selectOne, target: nil, action: nil)
        control.segmentDistribution = .fillEqually
        control.selectedSegment = modules.firstIndex { $0.id == selected } ?? -1
        for (index, module) in modules.enumerated() { control.setToolTip(module.title, forSegment: index) }
        return control
    }

    @objc private func pick(_ sender: NSSegmentedControl) {
        guard let row = rows.first(where: { $0.control === sender }),
              row.ids.indices.contains(sender.selectedSegment) else { return }
        // The rows are one choice: a pick in one clears the other.
        for other in rows where other.control !== sender { other.control.selectedSegment = -1 }
        onSelect(row.ids[sender.selectedSegment])
    }
}
