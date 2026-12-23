/// Whether a recognised tap should really become a click.
enum ClickPolicy {
    private static let slack = 0.05

    /// A trackpad that was pressed, not only touched, already clicked: a middle click on top would be a second one.
    static func suppresses(_ tap: Tap, buttonHeld: Bool, secondsSinceClick: Double) -> Bool {
        buttonHeld || secondsSinceClick <= tap.duration + slack
    }
}

enum TrackpadFilter {
    /// MultitouchSupport also lists the Magic Mouse, whose surface is taller than wide.
    /// Unknown dimensions (0 x 0) are taken for a trackpad.
    static func isTrackpad(width: Int32, height: Int32) -> Bool {
        width >= height
    }
}

/// The macOS three-finger settings that would react to the same touch.
struct SystemGestures: Equatable {
    let threeFingerDrag: Bool
    /// 0 is off; anything else is "Look up & data detectors: tap with three fingers".
    let threeFingerTap: Int

    var conflicts: [String] {
        [
            threeFingerDrag ? "macOS three-finger drag is on" : nil,
            threeFingerTap != 0 ? "macOS \"Look up\" uses the three-finger tap" : nil,
        ].compactMap { $0 }
    }
}
