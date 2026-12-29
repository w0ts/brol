import Observation

/// What the menu and the settings pane both show and change.
@MainActor
@Observable
final class MurmurationSettings {
    var choices: MurmurationChoices
    /// The module is on, so that its program can be asked to forget.
    var canForget = false

    init(_ choices: MurmurationChoices) {
        self.choices = choices
    }
}
