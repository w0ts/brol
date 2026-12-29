import AppKit
import os

/// What the app around it is, and what it wants.
public struct MirrorHost {
    let helpers: URL
    let logSubsystem: String
    let adb: URL?
    let defaults: UserDefaults
    let predecessor: String?
    let hasShortAddress: Bool

    /// - `helpers`: the folder with `tg-mirror` and `tg-mirror-capture`, as Contents/Helpers.
    /// - `adb`: the program itself, taken without a check. `nil`: Google's own from the usual places.
    /// - `defaults`: where the choices are kept, under `mirror.*`.
    /// - `predecessor`: the bundle identifier of an app that did this before. Its choices are taken over.
    /// - `hasShortAddress`: also http://goggles.localhost/, for which this listens on port 80 of this Mac.
    public init(helpers: URL, logSubsystem: String, adb: URL? = nil, defaults: UserDefaults = .standard,
                predecessor: String? = nil, hasShortAddress: Bool = false) {
        (self.helpers, self.logSubsystem, self.adb) = (helpers, logSubsystem, adb)
        (self.defaults, self.predecessor, self.hasShortAddress) = (defaults, predecessor, hasShortAddress)
    }
}

/// All of it, for an app: one of these, made once, on from `start` to `stop`.
@MainActor
public final class GogglesMirror {
    /// The Mac's screen in the goggles. `nil`: a helper is not where it should be.
    public let engine: MirrorEngine?
    /// The goggles' web page over USB.
    public let page: CablePage
    /// Ready-made menu items, and what they do. `nil` as `engine`.
    public let menu: MirrorMenu?
    /// Something of `state` or `page` is another one now.
    public var onChange: (() -> Void)?
    private let predecessor: String?
    private var hadGoggles = false
    private var observer: (any NSObjectProtocol)?

    public convenience init(_ host: MirrorHost) {
        let choices = MirrorChoices(defaults: host.defaults)
        if let old = host.predecessor { choices.takeOver(from: old) }
        let adb = Adb(host.adb)
        let log = Logger(subsystem: host.logSubsystem, category: "goggles")
        let capture = host.helpers.appending(path: "tg-mirror-capture")
        let isWhole = FileManager.default.isExecutableFile(atPath: capture.path)
        let engine = isWhole ? MirrorEngine(host.helpers.appending(path: "tg-mirror"), adb: adb, choices: choices) : nil
        if engine == nil { log.error("a helper is not in its folder") }
        self.init(engine, CablePage(adb: adb, hasShortAddress: host.hasShortAddress, log: log), predecessor: host.predecessor)
    }

    init(_ engine: MirrorEngine?, _ page: CablePage, predecessor: String? = nil) {
        (self.engine, self.page, self.predecessor) = (engine, page, predecessor)
        menu = engine.map { MirrorMenu($0, page: page) }
        engine?.onChange = { [weak self] _ in self?.changed() }
        page.onChange = { [weak self] in self?.changed() }
    }

    public var state: MirrorState { engine?.state ?? .failed(MirrorError.noProgram.text) }

    /// The app that did this before, while it runs. Whether it ends is up to the user.
    public var runningPredecessor: NSRunningApplication? {
        predecessor.flatMap { NSRunningApplication.runningApplications(withBundleIdentifier: $0).first { !$0.isTerminated } }
    }

    public func start() {
        page.start()
        guard observer == nil, let predecessor else { return }
        // it takes its way to the goggles with it, also when we use that
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            guard app?.bundleIdentifier == predecessor else { return }
            MainActor.assumeIsolated { self?.page.lookAgain() }
        }
    }

    /// Before the app ends, or when the user switches this off. It waits until tg-mirror is gone.
    public func stop() {
        if let observer { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observer = nil
        page.stop()
        engine?.stop()
    }

    /// Whenever the user looks: what is said is about now. `items` does it too.
    public func lookAgain() {
        engine?.lookAgain()
        page.lookAgain()
    }

    /// For a menu that is about to open.
    public func items() -> [NSMenuItem] {
        if let menu { return menu.items() }
        let broken = NSMenuItem(title: state.text, action: nil, keyEquivalent: "")
        broken.isEnabled = false
        return [broken]
    }

    private func changed() {
        let hasGoggles = page.state == .ready
        let came = hasGoggles && !hadGoggles
        hadGoggles = hasGoggles
        if came { engine?.gogglesCame() }
        menu?.update()
        onChange?()
    }
}
