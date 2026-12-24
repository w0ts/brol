import BrolKit
import Foundation

/// Time Machine's snapshots on this Mac. While one exists, deleting a file that is in it frees nothing.
enum Snapshots {
    private static let tool = "/usr/bin/tmutil"

    static func dates(in list: String) -> [String] {
        list.matches(of: /com\.apple\.TimeMachine\.(\d{4}-\d\d-\d\d-\d{6})\.local/).map { String($0.1) }
    }

    static func date(_ text: String) -> Date? {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd-HHmmss"
        return format.date(from: text)
    }

    static func all() async throws -> [CleanupItem] {
        let list = try await CommandRunner.run(tool, ["listlocalsnapshots", "/"], timeout: 30)
        guard list.status == 0 else { throw CleanupError.failed("Time Machine's snapshots could not be listed") }
        let found = dates(in: list.output)
        guard !found.isEmpty else { return [] }
        let status = try await CommandRunner.run(tool, ["status"], timeout: 30)
        let isIdle = status.status == 0 && status.output.contains("Running = 0")
        return found.map { date in
            CleanupItem(
                kind: .snapshot, path: date, changed: Self.date(date),
                note: "holds on to everything deleted since then", blocked: isIdle ? nil : "Time Machine is backing up"
            )
        }
    }

    static func delete(_ date: String) async throws {
        let result = try await CommandRunner.run(tool, ["deletelocalsnapshots", date], timeout: 300)
        let left = try await CommandRunner.run(tool, ["listlocalsnapshots", "/"], timeout: 30)
        guard result.status == 0, left.status == 0, !dates(in: left.output).contains(date) else {
            throw CleanupError.failed("macOS did not delete the snapshot")
        }
    }
}
