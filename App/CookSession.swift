import Foundation
import Combine
import CombustionBLE
import CollagenKinetics

/// Feeds one probe's temperature log into the collagen model.
///
/// Reads the SDK's per-session log rather than live readings: every point has a
/// sequence number, and time = sequence × sample period, so the integral is
/// exact in time and fills itself back in after the phone loses the probe.
@MainActor
final class CookSession: ObservableObject {
    let probe: Probe
    let liveActivity: LiveActivityController

    @Published private(set) var summary: CollagenSummary?
    @Published private(set) var inMeatSensors: Set<Int> = []
    @Published private(set) var latestSample: ProbeSample?
    /// One point a minute, for the temperature graph.
    @Published private(set) var graphPoints: [GraphPoint] = []
    /// The core temperature from now to the estimated done time, for the graph.
    /// Worked out once a minute, when a graph point is added.
    @Published private(set) var coreForecast: [TemperatureForecastPoint] = []
    @Published private(set) var bridgedGapMinutes: Double = 0
    /// The clock time of sample time 0, so the card can show clock times.
    /// The probe only counts samples, so this is worked out from when they
    /// arrive: the newest sample is about now. Arrival can only be late, so the
    /// earliest result is the best one.
    @Published private(set) var startDate: Date?

    @Published private(set) var cut: CutProfile
    /// The probe's name in this app, for notifications and the Live Activity.
    private(set) var name: String
    var target: Double { cut.target }

    private(set) var parameters: KineticParameters
    private var integrator: CollagenIntegrator
    private var samples: [ProbeSample] = []
    private var sessionID: UInt32?
    private var processedCount = 0
    private var processedLastSequence: UInt32?
    private var notifiedDone = false
    private var notifiedSoon = false
    private var subscriptions = Set<AnyCancellable>()

    private static let historySpacing: TimeInterval = 60
    private static let soonThreshold: TimeInterval = 30 * 60
    private static let forecastHorizon: TimeInterval = 12 * 3600

    init(probe: Probe, parameters: KineticParameters, cut: CutProfile, name: String) {
        self.probe = probe
        self.name = name
        self.parameters = parameters
        self.cut = cut
        self.integrator = CollagenIntegrator(parameters: parameters)
        self.liveActivity = LiveActivityController(probeID: probe.uniqueIdentifier, probeName: name)

        // connect() keeps reconnecting and downloads the probe's stored log.
        probe.connect()

        // Status notifications arrive with each sample, also in the background.
        probe.objectWillChange
            .receive(on: DispatchQueue.main)
            .throttle(for: .seconds(2), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        // Backstop: the SDK batches log back-fill on its own timer.
        Timer.publish(every: 5, on: .main, in: .common)
            .autoconnect()
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &subscriptions)

        refresh()
    }

    func update(parameters: KineticParameters) {
        self.parameters = parameters
        quietly { rebuild() }
    }

    func update(name: String) {
        self.name = name
        liveActivity.probeName = name
    }

    func update(cut: CutProfile) {
        guard cut != self.cut else { return }
        self.cut = cut
        graphPointsChanged = true // The forecast runs to the new target.
        quietly { publish() }
    }

    /// The person just changed a setting and can see the result, so don't alert
    /// for it. A target that moved out of reach again can alert later.
    private func quietly(_ change: () -> Void) {
        notifiedDone = true
        notifiedSoon = true
        change()
        notifiedDone = summary?.reachedTarget ?? false
        notifiedSoon = notifiedDone || (summary?.secondsToTarget.map { $0 < Self.soonThreshold } ?? false)
    }

    // MARK: - Ingest

    func refresh() {
        guard let log = probe.temperatureLogs.last else { return }
        let period = Double(log.sessionInformation.samplePeriod) / 1000

        if log.id != sessionID {
            sessionID = log.id
            startDate = nil
            notifiedDone = false
            notifiedSoon = false
            samples = log.dataPoints.map { Self.sample(from: $0, period: period) }
            processedCount = samples.count
            processedLastSequence = log.dataPoints.last?.sequenceNum
            rebuild()
            return
        }

        let points = log.dataPoints
        guard points.count != processedCount || points.last?.sequenceNum != processedLastSequence else { return }

        // Points are kept sorted by sequence number. If the point at our old end
        // is unchanged, nothing was inserted before it and we can just append.
        let appendOnly = processedCount > 0
            && points.count > processedCount
            && points[processedCount - 1].sequenceNum == processedLastSequence

        let newSamples = points[(appendOnly ? processedCount : 0)...].map { Self.sample(from: $0, period: period) }
        processedCount = points.count
        processedLastSequence = points.last?.sequenceNum

        if appendOnly {
            samples.append(contentsOf: newSamples)
            for s in newSamples { ingest(s) }
            publish()
        } else {
            samples = newSamples
            rebuild()
        }
    }

    private func rebuild() {
        integrator = CollagenIntegrator(parameters: parameters)
        graphPoints = []
        coreForecast = []
        for s in samples { ingest(s) }
        publish()
    }

    private func ingest(_ s: ProbeSample) {
        integrator.add(s)
        if graphPoints.last.map({ s.time - $0.time >= Self.historySpacing }) ?? true {
            graphPoints.append(GraphPoint(sample: s, conversion: integrator.limitingConversion ?? 0))
            graphPointsChanged = true
        }
    }

    private var graphPointsChanged = false

    /// About 100 points from now to the estimated done time. Empty when the
    /// target is reached, or when there is no estimate or it's too far off to
    /// mean much: drawn to scale, it would squeeze the cook so far into a sliver.
    private func updateCoreForecast() {
        guard graphPointsChanged else { return }
        graphPointsChanged = false
        guard let s = summary, !s.reachedTarget, let eta = s.secondsToTarget,
              eta > 0, eta <= Self.forecastHorizon else {
            coreForecast = []
            return
        }
        coreForecast = integrator.coreForecast(for: eta, step: max(60, eta / 100))
    }

    private static func sample(from point: LoggedProbeDataPoint, period: TimeInterval) -> ProbeSample {
        // The virtual surface sensor is the outermost sensor still in the meat
        // (T4…T7); everything from the tip up to it counts as in the meat.
        let surfaceIndex = Int(point.virtualSurface.rawValue) + 3
        return ProbeSample(time: Double(point.sequenceNum) * period,
                           temperatures: point.temperatures.values,
                           inMeatSensors: Array(0...surfaceIndex))
    }

    // MARK: - Output

    private func publish() {
        summary = integrator.summary(target: target)
        updateCoreForecast()
        inMeatSensors = Set(integrator.lastSample?.inMeatSensors ?? [])
        latestSample = integrator.lastSample
        if let last = integrator.lastSample {
            let start = Date().addingTimeInterval(-last.time)
            if startDate.map({ start < $0 }) ?? true { startDate = start }
        }
        bridgedGapMinutes = integrator.bridgedGapSeconds / 60
        notifyIfNeeded()
        liveActivity.update(with: summary, sample: integrator.lastSample, points: graphPoints, forecast: coreForecast,
                            startDate: startDate, cutName: cut.name, fahrenheit: UserDefaults.standard.object(forKey: "useFahrenheit") as? Bool ?? true)
    }

    // MARK: - Live Activity

    var liveActivityEnabled: Bool { liveActivity.isEnabled }

    func setLiveActivity(enabled: Bool) {
        objectWillChange.send()
        liveActivity.setEnabled(enabled)
        if enabled { publish() }
    }

    func resumeLiveActivity() {
        liveActivity.resume()
    }

    private func notifyIfNeeded() {
        guard let s = summary else { return }
        let name = "\(cut.name), \(self.name)"
        if s.reachedTarget, !notifiedDone {
            notifiedDone = true
            notifiedSoon = true
            Notifier.post(id: "done-\(probe.uniqueIdentifier)",
                          title: "Collagen target reached",
                          body: "\(name): \(Int((s.conversion * 100).rounded())) % converted at the coldest sensor.")
        } else if !notifiedSoon, let eta = s.secondsToTarget, eta < Self.soonThreshold {
            notifiedSoon = true
            Notifier.post(id: "soon-\(probe.uniqueIdentifier)",
                          title: "Done in approximately 30 minutes",
                          body: "\(name) is near the collagen target.")
        }
    }

    /// Saved copy of this cook, thinned to one sample a minute.
    func makeRecord(name: String, doneness: Doneness?, notes: String) -> CookRecord {
        var kept: [ProbeSample] = []
        for s in samples where kept.last.map({ s.time - $0.time >= Self.historySpacing }) ?? true {
            kept.append(s)
        }
        if let last = samples.last, kept.last != last { kept.append(last) }
        return CookRecord(date: Date(), name: name, cutID: cut.id, samples: kept, doneness: doneness, notes: notes,
                          startDate: startDate)
    }
}
