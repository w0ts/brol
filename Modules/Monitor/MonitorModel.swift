import Observation

/// Takes a reading every second while the module runs, so that the graphs have a past when the panel opens.
@MainActor
@Observable
final class MonitorModel {
    private static let period = Duration.seconds(1)
    /// Clocks and frames need a second look; the panel should not wait a whole period for it.
    private static let secondLook = Duration.milliseconds(300)
    private static let detailPeriod = Duration.seconds(2)
    private static let processPeriod = Duration.seconds(2)
    /// Between two looks at the network while the panel is closed. One takes five seconds of waiting and 0.05 of work.
    private static let networkPause = 10

    private(set) var reading: Reading?
    private(set) var history = History()
    /// The section whose sub panel is open.
    private(set) var section: Section?
    /// Of `section`; nil until its first look.
    private(set) var details: Details?
    @ObservationIgnored private(set) var isDetailed = false
    @ObservationIgnored var onReading: (Reading) -> Void = { _ in }
    @ObservationIgnored var onDetails: () -> Void = {}
    @ObservationIgnored private let sampler = Sampler()
    @ObservationIgnored private let detailReader = DetailReader()
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var detailLoop: Task<Void, Never>?
    /// These run with the module, so that the lists of apps are there as soon as a sub panel opens.
    @ObservationIgnored private var processLoops: [Task<Void, Never>] = []
    @ObservationIgnored private var sensorLoop: Task<Void, Never>?

    func start() {
        run()
        processLoops.forEach { $0.cancel() }
        processLoops = [watchProcesses(), watchNetwork()]
    }

    func stop() {
        hideDetails()
        loop?.cancel()
        loop = nil
        processLoops.forEach { $0.cancel() }
        processLoops = []
    }

    /// Reads everything the panel shows, until `hideDetails`. Returns with the first such reading in place, and with the
    /// details of `section` if the panel is only about that one.
    func showDetails(of section: Section? = nil) async {
        guard loop != nil else { return }
        loop?.cancel()
        isDetailed = true
        if let sample = await sampler.read(detailed: true) { show(sample) }
        let first = if let section { await detailReader.read(section) } else { Details?.none }
        // Stopped in the meantime.
        guard loop != nil else { return }
        run(after: Self.secondLook)
        watchSensors()
        guard let section else { return }
        select(section)
        details = first
    }

    func hideDetails() {
        isDetailed = false
        select(nil)
        sensorLoop?.cancel()
        sensorLoop = nil
    }

    func select(_ section: Section?) {
        guard section != self.section else { return }
        self.section = section
        details = nil
        detailLoop?.cancel()
        detailLoop = section.map { section in
            Task { [weak self, detailReader] in
                while !Task.isCancelled {
                    let details = await detailReader.read(section)
                    guard !Task.isCancelled, let self else { return }
                    self.details = details
                    onDetails()
                    do { try await Task.sleep(for: Self.detailPeriod) } catch { return }
                }
            }
        }
    }

    private func watchProcesses() -> Task<Void, Never> {
        Task { [detailReader] in
            while !Task.isCancelled {
                await detailReader.lookAtProcesses()
                do { try await Task.sleep(for: Self.processPeriod) } catch { return }
            }
        }
    }

    /// Nearly without a pause while the panel is open.
    private func watchNetwork() -> Task<Void, Never> {
        Task { [weak self, detailReader] in
            while !Task.isCancelled {
                await detailReader.lookAtNetwork()
                for _ in 0..<Self.networkPause {
                    do { try await Task.sleep(for: Self.period) } catch { return }
                    guard let self else { return }
                    if isDetailed { break }
                }
            }
        }
    }

    private func watchSensors() {
        sensorLoop?.cancel()
        sensorLoop = Task { [detailReader] in
            await detailReader.forget()
            while !Task.isCancelled {
                await detailReader.lookAround()
                do { try await Task.sleep(for: Self.period) } catch { return }
            }
        }
    }

    private func run(after delay: Duration = .zero) {
        loop?.cancel()
        loop = Task { [weak self, sampler] in
            do { try await Task.sleep(for: delay) } catch { return }
            while !Task.isCancelled {
                guard let detailed = self?.isDetailed else { return }
                let sample = await sampler.read(detailed: detailed)
                guard !Task.isCancelled else { return }
                if let sample { self?.show(sample) }
                do { try await Task.sleep(for: Self.period) } catch { return }
            }
        }
    }

    private func show(_ sample: Sampler.Sample) {
        reading = sample.reading
        if sample.isNew { history = history.adding(sample.reading) }
        onReading(sample.reading)
    }
}
