import Observation

/// Takes a reading every second while the module runs, so that the graphs have a past when the panel opens.
@MainActor
@Observable
final class MonitorModel {
    private static let period = Duration.seconds(1)
    /// Clocks and frames need a second look; the panel should not wait a whole period for it.
    private static let secondLook = Duration.milliseconds(300)
    private static let detailPeriod = Duration.seconds(2)
    /// Between two looks at the processes, and at the network, which takes five seconds of waiting by itself. Without a
    /// panel to show them they are rare: they were 40 percent of the work, and `nettop` a sixth on top (2026-12-27).
    private static let processPause = (open: Duration.seconds(2), closed: Duration.seconds(10))
    private static let networkPause = (open: Duration.seconds(1), closed: Duration.seconds(30))
    /// Room for macOS to wake the processor once for several things.
    private static let slack = (open: Duration.milliseconds(50), closed: Duration.milliseconds(250))

    private(set) var reading: Reading?
    private(set) var history = History()
    /// The section whose sub panel is open.
    private(set) var section: Section?
    /// Of `section`; nil until its first look.
    private(set) var details: Details?
    /// Whether the CPU in the power list shows its parts.
    private(set) var isCPUOpen = false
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
        watchProcesses()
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
        // Looks at once, and often from now on.
        watchProcesses()
        if let sample = await sampler.read(detailed: true) { show(sample) }
        await detailReader.lookAfresh()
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
                    do { try await Task.sleep(for: details.isMeasuringPower ? Self.secondLook : Self.detailPeriod) } catch { return }
                }
            }
        }
    }

    func toggleCPU() {
        isCPUOpen.toggle()
        // The panel has another height now.
        onDetails()
    }

    private func watchProcesses() {
        processLoops.forEach { $0.cancel() }
        processLoops = [
            repeating(Self.processPause) { [detailReader] in await detailReader.lookAtProcesses() },
            repeating(Self.networkPause) { [detailReader] in await detailReader.lookAtNetwork() },
        ]
    }

    /// The second look comes soon even without a panel: only two together tell something.
    private func repeating(_ pause: (open: Duration, closed: Duration), _ look: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        Task { [weak self] in
            var isFirst = true
            while !Task.isCancelled {
                await look()
                guard let isOpen = self?.isDetailed else { return }
                let isSoon = isOpen || isFirst
                isFirst = false
                do {
                    try await Task.sleep(for: isSoon ? pause.open : pause.closed, tolerance: isSoon ? Self.slack.open : Self.slack.closed)
                } catch { return }
            }
        }
    }

    private func watchSensors() {
        sensorLoop?.cancel()
        sensorLoop = Task { [detailReader] in
            // `showDetails` took the first look.
            var pause = Self.secondLook
            while !Task.isCancelled {
                do { try await Task.sleep(for: pause) } catch { return }
                await detailReader.lookAround()
                pause = Self.period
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
                do { try await Task.sleep(for: Self.period, tolerance: detailed ? Self.slack.open : Self.slack.closed) } catch { return }
            }
        }
    }

    private func show(_ sample: Sampler.Sample) {
        reading = sample.reading
        if sample.isNew { history = history.adding(sample.reading) }
        onReading(sample.reading)
    }
}
