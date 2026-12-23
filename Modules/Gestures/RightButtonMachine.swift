/// What to do with each right button event. A press is held back until it is known to be a click (given
/// back to the app) or a drawing (never seen by the app), so the app can never be left with a pressed button.
struct RightButtonMachine: Equatable, Sendable {
    /// Movement, in points, that turns a press into a drawing.
    static let threshold = 10.0
    /// Closer points add nothing to the shape or the trail.
    static let spacing = 2.0
    /// Far more than a gesture needs. A very long drag must not slow the event tap down.
    static let longest = 2000

    enum Phase: Equatable, Sendable {
        case idle
        /// Pressed and held back.
        case pending(GesturePoint)
        case drawing([GesturePoint])
        /// The press went to the app, so the rest of it does too.
        case native
    }

    enum Verdict: Equatable, Sendable {
        case pass
        case swallow
        /// Swallow, and keep the event to give it back later.
        case hold
        /// Let the pointer move, without the button.
        case moveOnly
        /// Deliver the held press, then this release.
        case replayClick
    }

    enum Effect: Equatable, Sendable {
        case none
        case begin([GesturePoint])
        case extend(GesturePoint)
        case finish([GesturePoint])
        /// Erase the trail of a drawing that will not be finished.
        case cancel
    }

    struct Step: Equatable, Sendable {
        let machine: RightButtonMachine
        let verdict: Verdict
        let effect: Effect
    }

    let phase: Phase

    init(phase: Phase = .idle) {
        self.phase = phase
    }

    /// `native`: this press is not ours (excluded app, modifier held, nothing to recognise).
    func down(at point: GesturePoint, native: Bool) -> Step {
        step(native ? .native : .pending(point), native ? .pass : .hold, erasing)
    }

    func drag(to point: GesturePoint) -> Step {
        switch phase {
        case .idle, .native:
            return step(phase, .pass)
        case .pending(let start):
            guard start.distance(to: point) > Self.threshold else { return step(phase, .moveOnly) }
            return step(.drawing([start, point]), .moveOnly, .begin([start, point]))
        case .drawing(let points):
            guard let last = points.last, last.distance(to: point) >= Self.spacing,
                  points.count < Self.longest else { return step(phase, .moveOnly) }
            return step(.drawing(points + [point]), .moveOnly, .extend(point))
        }
    }

    func up(at point: GesturePoint) -> Step {
        switch phase {
        case .idle, .native:
            return step(.idle, .pass)
        case .pending:
            return step(.idle, .replayClick)
        case .drawing(let points):
            return step(.idle, .swallow, .finish(points.last == point ? points : points + [point]))
        }
    }

    /// The tap was off, the Mac slept or the module stops: events may have been missed. A held press is
    /// dropped, never delivered, as its release may be gone already.
    func interrupted() -> Step {
        step(.idle, .pass, erasing)
    }

    private var erasing: Effect {
        if case .drawing = phase { return .cancel }
        return .none
    }

    private func step(_ phase: Phase, _ verdict: Verdict, _ effect: Effect = .none) -> Step {
        Step(machine: RightButtonMachine(phase: phase), verdict: verdict, effect: effect)
    }
}
