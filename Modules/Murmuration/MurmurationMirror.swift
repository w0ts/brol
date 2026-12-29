import Foundation

/// Starts and stops the app's program, and knows how it goes.
@MainActor
final class MurmurationMirror {
    private(set) var state = MurmurationState.off {
        didSet {
            if case .several(let names) = state { found = names }
            if state != oldValue { onChange() }
        }
    }
    /// The names to choose from, when there were several.
    private(set) var found: [String] = []
    var onChange: () -> Void = {}
    private let program: URL
    /// Asked before each start.
    private let verify: () throws -> Void
    private var mirror: MurmurationProcess?
    /// Which start it is: what an earlier one still says does not count.
    private var run = 0

    init(_ program: URL, verify: @escaping () throws -> Void) {
        self.program = program
        self.verify = verify
    }

    func start(_ choices: MurmurationChoices, screens: [MurmurationScreen]) {
        guard !state.isRunning else { return }
        guard let arguments = choices.arguments(screens: screens) else {
            state = .failed("Selected screen not connected")
            return
        }
        launch(arguments, from: .starting)
    }

    /// The next goggles need a code again.
    func forgetGoggles() {
        stop()
        found = []
        launch(["--app", "--forget"], from: .off)
    }

    func stop() {
        run += 1
        mirror?.stopAndWait()
        mirror = nil
        state = .off
    }

    /// nil: the user does not want to.
    func type(code: String?) {
        guard let code else { return stop() }
        mirror?.write(code)
    }

    private func launch(_ arguments: [String], from first: MurmurationState) {
        run += 1
        let mine = run
        do {
            try verify()
            state = first
            mirror = try MurmurationProcess(program, arguments) { [weak self] line in
                guard let self, run == mine else { return }
                state = state.after(line)
            } ended: { [weak self] in
                guard let self, run == mine else { return }
                state = state.afterEnd()
                mirror = nil
            }
        } catch {
            state = .failed(error.localizedDescription)
        }
    }
}
