import Foundation

/// The helper process named "Claude Voice" that `voice-say` and `voice-ask` look for.
@MainActor
final class MarkerProcess {
    enum Failure: LocalizedError {
        case missing(String)

        var errorDescription: String? {
            switch self {
            case .missing(let path): "helper missing from the app: \(path)"
            }
        }
    }

    private let executable: URL
    private var process: Process?
    private var input: Pipe?

    init(executable: URL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/Claude Voice")) {
        self.executable = executable
    }

    var isRunning: Bool { process?.isRunning == true }

    /// Starts the helper unless it already runs (also brings it back if something killed it).
    func ensureRunning() throws {
        guard !isRunning else { return }
        guard FileManager.default.isExecutableFile(atPath: executable.path) else {
            throw Failure.missing(executable.path)
        }
        let next = Process()
        let pipe = Pipe()
        next.executableURL = executable
        next.standardInput = pipe
        try next.run()
        process = next
        input = pipe
    }

    func stop() {
        process?.terminate()
        process = nil
        input = nil
    }
}
