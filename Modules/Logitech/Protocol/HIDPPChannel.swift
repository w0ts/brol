/// One HID++ endpoint: an IOKit device, or a fake in tests.
@MainActor
protocol HIDPPLink: AnyObject {
    /// Called with every input report.
    var onReport: (@MainActor ([UInt8]) -> Void)? { get set }
    func write(_ bytes: [UInt8]) throws
}

/// Requests matched to their replies over one link; everything else is a notification.
@MainActor
final class HIDPPChannel {
    private struct Pending {
        let request: HIDPPReport
        let continuation: CheckedContinuation<HIDPPReport, any Error>
    }

    private let link: any HIDPPLink
    private let timeout: Duration
    private var pending: [Int: Pending] = [:]
    private var observers: [Int: @MainActor (HIDPPReport) -> Void] = [:]
    private var lastID = 0
    private var isClosed = false

    init(link: any HIDPPLink, timeout: Duration = .seconds(2)) {
        self.link = link
        self.timeout = timeout
        link.onReport = { [weak self] bytes in self?.receive(bytes) }
    }

    func request(_ request: HIDPPReport) async throws -> HIDPPReport {
        guard !isClosed else { throw HIDPPError.closed }
        lastID += 1
        let id = lastID
        return try await withCheckedThrowingContinuation { continuation in
            pending[id] = Pending(request: request, continuation: continuation)
            do {
                try link.write(request.bytes)
            } catch {
                finish(id, with: .failure(HIDPPError.write(error.localizedDescription)))
                return
            }
            Task { [weak self, timeout] in
                try? await Task.sleep(for: timeout)
                self?.finish(id, with: .failure(HIDPPError.timeout))
            }
        }
    }

    /// Writes without waiting for the reply: for undoing a setting while the module stops.
    func post(_ report: HIDPPReport) throws {
        guard !isClosed else { throw HIDPPError.closed }
        try link.write(report.bytes)
    }

    /// Returns the token for `removeObserver`.
    func observe(_ handler: @escaping @MainActor (HIDPPReport) -> Void) -> Int {
        lastID += 1
        observers[lastID] = handler
        return lastID
    }

    func removeObserver(_ token: Int) {
        observers[token] = nil
    }

    /// Fails every waiting request; the device is gone.
    func close() {
        isClosed = true
        link.onReport = nil
        observers = [:]
        for id in Array(pending.keys) { finish(id, with: .failure(HIDPPError.closed)) }
    }

    private func receive(_ bytes: [UInt8]) {
        guard let report = HIDPPReport(bytes: bytes) else { return }
        for (id, waiting) in pending.sorted(by: { $0.key < $1.key }) {
            switch HIDPPReply.matching(report, to: waiting.request) {
            case .answer: return finish(id, with: .success(report))
            case let .failure(error): return finish(id, with: .failure(error))
            case nil: continue
            }
        }
        for observer in observers.sorted(by: { $0.key < $1.key }) { observer.value(report) }
    }

    private func finish(_ id: Int, with result: Result<HIDPPReport, HIDPPError>) {
        guard let waiting = pending.removeValue(forKey: id) else { return }
        waiting.continuation.resume(with: result.mapError { $0 as any Error })
    }
}
