import AppKit
import MASShortcut
import RectangleUpstream

// The library binds to `NSUserDefaultsController.shared`, which is Brol's domain. These two
// shadow the library classes by name, so upstream's code binds to Rectangle's domain unchanged.

class MASShortcutView: UpstreamShortcutView {
    override func setAssociatedUserDefaultsKey(_ newKey: String!, withTransformerName transformerName: String!) {
        let binding = NSBindingName(MASShortcutBinding)
        guard let newKey else {
            unbind(binding)
            return
        }
        let options = transformerName.map { [NSBindingOption.valueTransformerName: $0] }
        bind(binding, to: RectangleStore.controller, withKeyPath: "values.\(newKey)", options: options)
    }
}

final class MASShortcutBinder: UpstreamShortcutBinder {
    private static let instance = MASShortcutBinder()

    override class func shared() -> MASShortcutBinder? { instance }

    override func bindShortcut(withDefaultsKey defaultsKeyName: String!, toAction action: (() -> Void)!) {
        guard !RectangleHost.isSuspended else {
            breakBinding(withDefaultsKey: defaultsKeyName)
            return
        }
        super.bindShortcut(withDefaultsKey: defaultsKeyName, toAction: action)
        // Replaces the binding `super` just made to the shared controller.
        bind(NSBindingName(defaultsKeyName), to: RectangleStore.controller,
             withKeyPath: "values.\(defaultsKeyName!)", options: bindingOptions as? [NSBindingOption: Any])
    }
}
