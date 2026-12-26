import Observation

/// Takes a reading every second while the module runs, so that the graphs have a past when the panel opens.
@MainActor
@Observable
final class MonitorModel {
    private static let period = Duration.seconds(1)
    /// Clocks and frames need a second look; the panel should not wait a whole period for it.
    private static let secondLook = Duration.milliseconds(300)
    private static let detailPeriod = Duration.seconds(2)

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
    @ObservationIgnored private var networkLoop: Task<Void, Never>?
    @ObservationIgnored private var temperatureLoop: Task<Void, Never>?

    func start() { run() }

    func stop() {
        hideDetails()
        loop?.cancel()
        loop = nil
    }

    /// Reads everything the panel shows, until `hideDetails`. Returns with the first such reading in place.
    func showDetails() async {
        guard loop != nil else { return }
        loop?.cancel()
        isDetailed = true
        if let sample = await sampler.read(detailed: true) { show(sample) }
        // Stopped in the meantime.
        guard loop != nil else { return }
        run(after: Self.secondLook)
        watchNetwork()
        watchTemperatures()
    }

    func hideDetails() {
        isDetailed = false
        select(nil)
        networkLoop?.cancel()
        networkLoop = nil
        temperatureLoop?.cancel()
        temperatureLoop = nil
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

    /// Runs from the moment the main panel opens: two looks take ten seconds, too long to start at the sub panel.
    private func watchNetwork() {
        networkLoop?.cancel()
        networkLoop = Task { [detailReader] in
            await detailReader.forget()
            while !Task.isCancelled {
                await detailReader.lookAtNetwork()
                do { try await Task.sleep(for: Self.period) } catch { return }
            }
        }
    }

    private func watchTemperatures() {
        temperatureLoop?.cancel()
        temperatureLoop = Task { [detailReader] in
            while !Task.isCancelled {
                await detailReader.noteTemperatures()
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
