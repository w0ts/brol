/// A finger on the surface; `x` and `y` are fractions (0...1) of the trackpad's size.
struct Finger: Equatable, Sendable {
    let id: Int
    let x: Double
    let y: Double
}

struct TapSettings: Equatable, Sendable {
    var fingers = 3
    /// From the first finger down to the last one up.
    var maxDuration = 0.3
    /// How far any finger may travel, as a fraction of the trackpad.
    var maxTravel = 0.05
}

struct Tap: Equatable, Sendable {
    let duration: Double
}

/// Recognises an N-finger tap from successive frames of one trackpad. A value: feeding returns a new one.
struct TapRecognizer: Sendable {
    /// Everything seen since the surface was last empty.
    private struct Touch: Sendable {
        let began: Double
        let origins: [Int: Finger]
        let mostAtOnce: Int
        let strayed: Bool
    }

    let settings: TapSettings
    private let touch: Touch?

    init(settings: TapSettings = TapSettings()) {
        self.init(settings: settings, touch: nil)
    }

    private init(settings: TapSettings, touch: Touch?) {
        self.settings = settings
        self.touch = touch
    }

    /// `fingers` are those on the surface at `time` (seconds). A tap is reported when the last one lifts.
    func feeding(_ fingers: [Finger], at time: Double) -> (recognizer: TapRecognizer, tap: Tap?) {
        guard !fingers.isEmpty else {
            return (TapRecognizer(settings: settings), touch.flatMap { tap(ending: $0, at: time) })
        }
        let previous = touch ?? Touch(began: time, origins: [:], mostAtOnce: 0, strayed: false)
        let origins = previous.origins.merging(fingers.map { ($0.id, $0) }) { first, _ in first }
        let strayed = previous.strayed || fingers.contains { travel(of: $0, from: origins[$0.id]) > settings.maxTravel }
        let next = Touch(
            began: previous.began, origins: origins,
            mostAtOnce: max(previous.mostAtOnce, fingers.count), strayed: strayed
        )
        return (TapRecognizer(settings: settings, touch: next), nil)
    }

    private func travel(of finger: Finger, from origin: Finger?) -> Double {
        guard let origin else { return 0 }
        let dx = finger.x - origin.x
        let dy = finger.y - origin.y
        return (dx * dx + dy * dy).squareRoot()
    }

    private func tap(ending touch: Touch, at time: Double) -> Tap? {
        let duration = time - touch.began
        guard touch.mostAtOnce == settings.fingers,
              touch.origins.count == settings.fingers,
              !touch.strayed,
              duration <= settings.maxDuration
        else { return nil }
        return Tap(duration: duration)
    }
}
