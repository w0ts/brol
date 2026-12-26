/// What the clicks outside Brol mean for an open panel.
///
/// macOS tells of a click on the panel's own bars as one in another app, and then the bars get it too. Closing at once
/// would let that same click open the panel again. So a click in the menu bar closes the panel only when it is over,
/// and the bars have not done it themselves.
struct OutsideClicks {
    enum Answer { case close, closeUnlessDone, stay }

    private var isPressedInMenuBar = false

    mutating func answer(isDown: Bool, isInMenuBar: Bool) -> Answer {
        if isDown {
            isPressedInMenuBar = isInMenuBar
            return isInMenuBar ? .stay : .close
        }
        // Without a press before it, this is the end of the click that opened the panel.
        defer { isPressedInMenuBar = false }
        return isPressedInMenuBar ? .closeUnlessDone : .stay
    }
}
