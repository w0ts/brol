import Foundation

/// A program that runs beside the app. Its input stays open as long as the app lives: tg-mirror ends with it.
@MainActor
final class HelperProcess {
    private let process = Process()
    private let input = Pipe()

    /// `ended` comes once, after the last line. `cut`: what a line is for this program.
    init(_ program: URL, _ arguments: [String], cut: any Cuts = Lines(), environment: [String: String]? = nil,
         line: @escaping @MainActor (String) -> Void,
         ended: @escaping @MainActor () -> Void) throws {
        let output = Pipe()
        process.executableURL = program
        process.arguments = arguments
        process.environment = environment
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        // a line written to a program that is just gone is an error here, not the end of the app
        guard fcntl(input.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1) == 0 else {
            throw MirrorError.noProgram
        }
        try process.run()
        let reader = output.fileHandleForReading
        // reading waits as long as the program is quiet: on a thread of its own, for Swift's are few and all share them
        let (said, says) = AsyncStream.makeStream(of: String.self)
        DispatchQueue(label: "MirrorKit.helper").async {
            var lines = cut
            while true {
                let data = reader.availableData
                if data.isEmpty { break }
                for text in lines.add(data) { says.yield(text) }
            }
            says.finish()
        }
        Task {
            for await text in said { line(text) }
            ended()
        }
    }

    func write(_ line: String) {
        do {
            try input.fileHandleForWriting.write(contentsOf: Data("\(line)\n".utf8))
        } catch {
            // it is gone; `ended` tells that
        }
    }

    var isRunning: Bool { process.isRunning }

    func stop() {
        if process.isRunning { process.terminate() }
    }

    /// Only for tg-mirror: it is gone at once, and with it its lock. The next one can start.
    func stopAndWait() {
        stop()
        process.waitUntilExit()
    }
}
