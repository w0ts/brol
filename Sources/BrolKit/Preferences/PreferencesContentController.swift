import AppKit
import SwiftUI

/// The right side of the window: the module's header, and under it the module's own settings.
final class PreferencesContentController: NSViewController {
    private let model: PreferencesModel
    private let header: NSHostingView<ModuleHeader>
    private let area = NSView()
    private var content: NSViewController?
    private var shownKey: PaneContentKey?

    init(model: PreferencesModel) {
        self.model = model
        header = NSHostingView(rootView: ModuleHeader(model: model))
        super.init(nibName: nil, bundle: nil)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func loadView() {
        view = NSView(frame: NSRect(x: 0, y: 0, width: 720, height: 740))
        header.sizingOptions = [.intrinsicContentSize]
        // Long text wraps instead of widening the window.
        header.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        for part in [header, area] as [NSView] {
            part.translatesAutoresizingMaskIntoConstraints = false
            view.addSubview(part)
            NSLayoutConstraint.activate([
                part.leadingAnchor.constraint(equalTo: view.leadingAnchor),
                part.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            ])
        }
        NSLayoutConstraint.activate([
            header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            area.topAnchor.constraint(equalTo: header.bottomAnchor),
            area.bottomAnchor.constraint(equalTo: view.bottomAnchor),
        ])
    }

    /// Cheap to call often: the settings are only rebuilt when another pane, or its availability, shows.
    func update() {
        loadViewIfNeeded()
        let key = model.contentKey
        guard key != shownKey else { return }
        shownKey = key
        remove()
        guard key.canEdit else { return }
        switch key.pane {
        case .general: show(SettingsControllers.hosting(GeneralPane(model: model)))
        case .module(let id): model.makeSettings(for: id).map(show)
        }
    }

    /// Drops the settings, and with them their observers and recorders.
    func remove() {
        content?.view.removeFromSuperview()
        content?.removeFromParent()
        content = nil
    }

    /// Forgets what is shown, so that the next `update` builds it afresh.
    func reset() {
        remove()
        shownKey = nil
    }

    private func show(_ next: NSViewController) {
        addChild(next)
        content = next
        next.view.translatesAutoresizingMaskIntoConstraints = false
        area.addSubview(next.view)
        // Upstream views with a fixed width keep it and are centred; the others fill the area.
        let fill = next.view.widthAnchor.constraint(equalTo: area.widthAnchor)
        fill.priority = .defaultLow
        NSLayoutConstraint.activate([
            fill,
            next.view.widthAnchor.constraint(lessThanOrEqualTo: area.widthAnchor),
            next.view.centerXAnchor.constraint(equalTo: area.centerXAnchor),
            next.view.topAnchor.constraint(equalTo: area.topAnchor, constant: 8),
            next.view.bottomAnchor.constraint(equalTo: area.bottomAnchor),
        ])
    }
}
