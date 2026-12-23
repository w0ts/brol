import Foundation

/// The mute state in the app's user defaults.
struct DefaultsMicStateStore: MicStateStore {
    private static let key = "micmute.state"

    let defaults: UserDefaults
    let report: (String) -> Void

    func load() -> MicState {
        guard let data = defaults.data(forKey: Self.key) else { return MicState() }
        do {
            return try JSONDecoder().decode(MicState.self, from: data)
        } catch {
            report("stored mic state is unreadable: \(error)")
            return MicState()
        }
    }

    func save(_ state: MicState) {
        do {
            defaults.set(try JSONEncoder().encode(state), forKey: Self.key)
        } catch {
            report("cannot store the mic state: \(error)")
        }
    }
}
