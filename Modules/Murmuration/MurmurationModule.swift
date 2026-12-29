import AppKit
import BrolKit
import MirrorKit

/// This Mac's screen in the goggles, and the goggles' web page. All of it is Murmuration's own MirrorKit; Brol switches it.
public final class MurmurationModule: BrolModule {
    private static let predecessor = StandaloneApp(bundleID: "io.github.w0ts.goggles-mirror", name: "Goggles Mirror")

    struct Incomplete: LocalizedError {
        let errorDescription: String? = "Brol incomplete. Reinstallation required"
    }

    public let id = "Murmuration"
    public let title = "Murmuration Screen Mirroring"
    public let permissions: [ModulePermission] = [.screenRecording]
    public let standaloneApps = [predecessor]
    public var onChange: () -> Void = {}
    public let symbol = "eyeglasses"
    public let summary = "Mirrors this Mac's screen to your goggles, over USB or Wi-Fi."

    private let helpers: URL
    private let defaults: UserDefaults
    /// Made when first switched on, and kept: MirrorKit wants to be there once.
    private var mirror: GogglesMirror?
    private var isOn = false

    public convenience init() {
        self.init(helpers: Bundle.main.bundleURL.appending(path: "Contents/Helpers"), defaults: .standard)
    }

    init(helpers: URL, defaults: UserDefaults) {
        (self.helpers, self.defaults) = (helpers, defaults)
    }

    /// Nothing is mirrored yet: that takes a click in the menu.
    public func start() throws {
        guard !isOn else { return }
        let mirror = mirror ?? GogglesMirror(MirrorHost(
            helpers: helpers, logSubsystem: "io.github.w0ts.brol", defaults: defaults,
            predecessor: Self.predecessor.bundleID
        ))
        guard mirror.engine != nil else { throw Incomplete() }
        mirror.onChange = { [weak self] in self?.onChange() }
        self.mirror = mirror
        isOn = true
        mirror.start()
    }

    public func stop() {
        guard isOn else { return }
        isOn = false
        mirror?.stop()
        onChange()
    }

    /// Only while the Mac's screen is visible in the goggles.
    public var statusImage: NSImage? {
        guard isStatusUrgent, let mirror else { return nil }
        return MirrorMenu.icon(for: mirror.state)
    }

    public var isStatusUrgent: Bool { isOn && mirror?.state.isShowing == true }

    public func menuItems() -> [NSMenuItem] { isOn ? mirror?.items() ?? [] : [] }
}
