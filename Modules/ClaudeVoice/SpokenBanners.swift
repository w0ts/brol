import BrolKit
import Foundation
import os
import UserNotifications

/// Shows every sentence Claude says as a banner, muted or not, titled with the session's name.
///
/// `voice-say` and `voice-ask` drop one file per sentence in `~/.claude/voice-said/`, but only while that folder
/// exists: it is made here and removed again by `stop`.
@MainActor
final class SpokenBanners {
    struct Banner: Equatable {
        let title: String
        let body: String
    }

    private static let freshSeconds: TimeInterval = 60

    private let directory: URL
    private let log = Logger(subsystem: "io.github.w0ts.brol", category: "claude-voice")
    private var watcher: DirectoryWatcher?

    init(directory: URL = MuteState.directoryURL.appendingPathComponent("voice-said", isDirectory: true)) {
        self.directory = directory
    }

    func start() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            log.error("no banners: \(error.localizedDescription, privacy: .public)")
            return
        }
        collect()
        watcher = DirectoryWatcher(directory: directory) { [weak self] in self?.collect() }
    }

    func stop() {
        watcher = nil
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try FileManager.default.removeItem(at: directory)
        } catch {
            log.error("cannot remove \(self.directory.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Also called by the slow poll, in case a watcher event is missed.
    func collect() {
        let sentences = take(now: Date())
        guard !sentences.isEmpty else { return }
        Task { await show(sentences.map(Self.banner)) }
    }

    /// Removes the waiting files and returns their sentences, oldest first, without those from before a crash.
    func take(now: Date) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
        return names.filter { $0.hasSuffix(".txt") }.sorted().compactMap { name in
            let url = directory.appendingPathComponent(name)
            let missed = MissedAlerts.missed(fileName: name, text: (try? String(contentsOf: url, encoding: .utf8)) ?? "")
            do {
                try FileManager.default.removeItem(at: url)
            } catch {
                // Left out, or it would come back as a banner every few seconds.
                log.error("cannot remove \(url.path, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return nil
            }
            let isFresh = now.timeIntervalSince(missed.date) < Self.freshSeconds
            return isFresh && !missed.sentence.isEmpty ? missed.sentence : nil
        }
    }

    /// "Bose session: the build is ready" gives "Claude: Bose session" and "The build is ready".
    static func banner(_ sentence: String) -> Banner {
        let session = MissedAlerts.session(of: sentence)
        guard session != "Claude", let colon = sentence.firstIndex(of: ":") else {
            return Banner(title: "Claude", body: sentence)
        }
        let rest = sentence[sentence.index(after: colon)...].trimmingCharacters(in: .whitespacesAndNewlines)
        guard !rest.isEmpty else { return Banner(title: "Claude", body: sentence) }
        return Banner(title: "Claude: \(session)", body: rest.prefix(1).uppercased() + rest.dropFirst())
    }

    private func show(_ banners: [Banner]) async {
        guard await NotificationAccess.refresh() == .allowed else {
            log.info("banners not shown: notifications are off")
            return
        }
        for banner in banners {
            let content = UNMutableNotificationContent()
            content.title = banner.title
            content.body = banner.body
            content.threadIdentifier = banner.title   // one stack per session; silent, since Claude speaks
            do {
                try await UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
            } catch {
                log.error("banner: \(error.localizedDescription, privacy: .public)")
            }
        }
    }
}
