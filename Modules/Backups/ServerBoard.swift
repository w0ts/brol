import BrolKit
import Foundation

/// What is known about each server, and which ones to ask again.
struct ServerBoard: Equatable, Sendable {
    static let period: TimeInterval = 6 * 3600
    /// With no answer from any server this Mac is probably offline; after this long it is worth a warning anyway.
    static let silence: TimeInterval = 24 * 3600

    private var found: [UUID: Finding] = [:]
    private var answered: [UUID: Date] = [:]
    private var misses: [UUID: Int] = [:]
    /// Since when no server at all has answered. Kept by the caller across launches.
    private(set) var silentSince: Date?

    init(silentSince: Date? = nil) {
        self.silentSince = silentSince
    }

    func findings(for servers: [BackupsConfig.Server]) -> [Finding] {
        servers.compactMap { found[$0.id] }
    }

    /// A server that did not answer is asked again at every check.
    func due(_ servers: [BackupsConfig.Server], now: Date) -> [BackupsConfig.Server] {
        servers.filter { server in answered[server.id].map { now.timeIntervalSince($0) >= Self.period } ?? true }
    }

    func adding(_ results: [(BackupsConfig.Server, CommandResult)], of all: Int, now: Date) -> ServerBoard {
        guard !results.isEmpty else { return self }
        var next = self
        let missing = results.filter { ServerCheck.isUnreachable($0.1) }
        let isSilent = missing.count == all
        next.silentSince = isSilent ? silentSince ?? now : nil
        let isLongSilent = next.silentSince.map { now.timeIntervalSince($0) >= Self.silence } ?? false
        for (server, result) in results {
            guard ServerCheck.isUnreachable(result) else {
                next.found[server.id] = ServerCheck.finding(for: server, result)
                next.answered[server.id] = now
                next.misses[server.id] = nil
                continue
            }
            // While nobody answers, a miss says nothing about this server.
            let count = (misses[server.id] ?? 0) + (isSilent ? 0 : 1)
            next.misses[server.id] = count
            next.answered[server.id] = nil
            let isCertain = isSilent ? isLongSilent : count > 1
            next.found[server.id] = isCertain ? ServerCheck.finding(for: server, result) : Finding(
                id: ServerCheck.id(server), name: server.name, level: .unknown,
                detail: isSilent ? "no server can be reached" : "no answer, trying again"
            )
        }
        return next
    }
}
