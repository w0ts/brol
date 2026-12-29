import CoreGraphics
import Foundation

/// Starts and stops tg-mirror, and knows how it goes.
@MainActor
public final class MirrorEngine {
    public private(set) var state = MirrorState.off {
        didSet {
            if case .several(let names) = state { found = names }
            since = .now
            if state != oldValue { onChange?(state) }
        }
    }
    /// The names to choose from, when there were several.
    private(set) var found: [String] = []
    public var onChange: ((MirrorState) -> Void)?
    public let choices: MirrorChoices
    /// How long a reason stays that nothing can look at again.
    var keepsReason = Duration.seconds(60)
    private var since = ContinuousClock.now
    let program: URL
    private let adb: Adb
    private let isAllowed: () -> Bool
    private(set) var mirror: HelperProcess?
    private var look: HelperProcess?
    /// Which start it was: what an earlier one still says does not count.
    private var run = 0

    /// `nil`: tg-mirror is not there.
    init?(_ program: URL, adb: Adb, choices: MirrorChoices, isAllowed: @escaping () -> Bool = { CGPreflightScreenCaptureAccess() }) {
        guard FileManager.default.isExecutableFile(atPath: program.path) else { return nil }
        self.program = program
        self.adb = adb
        self.choices = choices
        self.isAllowed = isAllowed
    }

    public var mayRecordScreen: Bool { isAllowed() }

    public func start(screens: [Screen]) {
        guard !state.isRunning else { return }
        do {
            guard isAllowed() else { throw MirrorError.notAllowed }
            let arguments = try Launch.arguments(
                choices.connection, goggles: choices.goggles, chosen: choices.screen, screens: screens)
            run += 1
            let mine = run
            state = .starting
            mirror = try HelperProcess(program, arguments, environment: environment) { [weak self] line in
                guard let self, run == mine else { return }
                state = state.after(line)
            } ended: { [weak self] in
                guard let self, run == mine else { return }
                state = state.afterEnd()
                mirror = nil
            }
        } catch let error as MirrorError {
            state = .failed(error.text)
        } catch {
            state = .failed(MirrorError.noProgram.text)
        }
    }

    public func stop() {
        run += 1
        mirror?.stopAndWait()
        mirror = nil
        state = .off
    }

    /// `nil`: the user does not want to.
    func type(code: String?) {
        guard let code else { return stop() }
        mirror?.write(code)
    }

    /// The next goggles need a code again.
    func forgetGoggles() {
        stop()
        (choices.goggles, found) = (nil, [])
        let mine = run
        do {
            mirror = try HelperProcess(program, ["--app", "--forget"], environment: environment, line: { [weak self] line in
                guard let self, run == mine else { return }
                if case .failed(let why) = MirrorState.off.after(line) { state = .failed(why) }
            }, ended: { [weak self] in
                guard let self, run == mine else { return }
                mirror = nil
            })
        } catch {
            state = .failed(MirrorError.noProgram.text)
        }
    }

    /// The reason in the status line is about now: when the menu opens it is looked at again.
    public func lookAgain() {
        switch state {
        case .away: lookAtGoggles()
        case .failed where since.duration(to: .now) > keepsReason: state = .off
        default: break
        }
    }

    /// Goggles have come: what went wrong before is over.
    func gogglesCame() {
        switch state {
        case .away: lookAtGoggles()
        case .failed: state = .off
        default: break
        }
    }

    private func lookAtGoggles() {
        guard look == nil else { return }
        let mine = run
        look = try? HelperProcess(program, ["--app", "--look"], environment: environment) { [weak self] line in
            guard let self, run == mine, case .away = state else { return }
            state = state.after(line)
        } ended: { [weak self] in
            self?.look = nil
        }
    }

    private var environment: [String: String] {
        Launch.environment(ProcessInfo.processInfo.environment, adb: adb.find())
    }
}
