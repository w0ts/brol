import os
import Synchronization

/// Takes frames on the framework's own thread and passes recognised taps on.
/// The C callback carries no context, hence the single shared instance.
final class FrameRouter: Sendable {
    static let shared = FrameRouter()

    private struct State {
        var onTap: (@Sendable (Tap) -> Void)?
        var settings = TapSettings()
        var recognizers: [UInt: TapRecognizer] = [:]
        var reportedBadFrame = false
    }

    private let state = Mutex(State())
    private let log = Logger(subsystem: "io.github.w0ts.brol", category: "MiddleClick")

    /// Passing nil ignores all further frames. Either way, half-seen touches are forgotten.
    func listen(_ onTap: (@Sendable (Tap) -> Void)?, settings: TapSettings = TapSettings()) {
        state.withLock { $0 = State(onTap: onTap, settings: settings) }
    }

    func receive(device: UInt, fingers: [Finger]?, at time: Double) {
        let (found, handler, firstBadFrame) = state.withLock { state -> (Tap?, (@Sendable (Tap) -> Void)?, Bool) in
            guard state.onTap != nil else { return (nil, nil, false) }
            guard let fingers else {
                let first = !state.reportedBadFrame
                state.reportedBadFrame = true
                state.recognizers[device] = nil
                return (nil, nil, first)
            }
            let step = (state.recognizers[device] ?? TapRecognizer(settings: state.settings)).feeding(fingers, at: time)
            state.recognizers[device] = step.recognizer
            return (step.tap, state.onTap, false)
        }
        if firstBadFrame {
            log.error("Unreadable trackpad frame: the MultitouchSupport record layout may have changed")
        }
        if let found { handler?(found) }
    }
}
