import AppKit
import BrolKit

/// The row of module icons at the top of the menu. Picking one keeps the menu open.
@MainActor
final class ModuleTabsView: NSView {
    private static let width: CGFloat = 320
    private static let inset: CGFloat = 10

    private let ids: [String]
    private let onSelect: (String) -> Void

    init(modules: [any BrolModule], selected: String, onSelect: @escaping (String) -> Void) {
        ids = modules.map(\.id)
        self.onSelect = onSelect
        super.init(frame: NSRect(x: 0, y: 0, width: Self.width, height: 36))
        let images = modules.map { module in
            let image = NSImage(systemSymbolName: module.symbol, accessibilityDescription: module.title)
            return image ?? NSImage()
        }
        let control = NSSegmentedControl(
            images: images, trackingMode: .selectOne, target: self, action: #selector(pick(_:))
        )
        control.segmentDistribution = .fillEqually
        control.selectedSegment = ids.firstIndex(of: selected) ?? 0
        for (index, module) in modules.enumerated() { control.setToolTip(module.title, forSegment: index) }
        control.frame = NSRect(x: Self.inset, y: 4, width: Self.width - 2 * Self.inset, height: 28)
        control.autoresizingMask = [.width]
        autoresizingMask = [.width]
        addSubview(control)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not loaded from a nib") }

    @objc private func pick(_ sender: NSSegmentedControl) {
        guard ids.indices.contains(sender.selectedSegment) else { return }
        onSelect(ids[sender.selectedSegment])
    }
}
