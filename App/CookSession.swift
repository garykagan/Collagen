import Foundation
import Combine
import CombustionBLE
import CollagenKinetics

/// Follows the cook on one probe: feeds its temperature log into the collagen
/// model, alerts, updates the Live Activity, and saves the cook as it goes.
///
/// Reads the SDK's per-session log rather than live readings: every point has a
/// sequence number, and time = sequence × sample period, so the integral is
/// exact in time and fills itself back in after the phone loses the probe.
///
/// The parts that don't need the SDK are in the CollagenKinetics package, with
/// tests: `CookTracker`, `LogDownload`, `CookAlerts`, `ActiveCook`,
/// `AutosaveSchedule` and `StartDateEstimate`.
@MainActor
final class CookSession: ObservableObject {
    let probe: Probe
    let liveActivity: LiveActivityController
    private let store: CookStore
    private let remember: (ActiveCook) -> Void

    /// nil until there are readings, and while older ones download: until then
    /// the hours in between are missing.
    @Published private(set) var summary: CollagenSummary?
    @Published private(set) var inMeatSensors: Set<Int> = []
    @Published private(set) var latestSample: ProbeSample?
    /// One point a minute, for the temperature graph.
    @Published private(set) var graphPoints: [GraphPoint] = []
    /// The core temperature from now to the estimated done time, for the graph.
    /// Worked out once a minute, when a graph point is added.
    @Published private(set) var coreForecast: [TemperatureForecastPoint] = []
    @Published private(set) var bridgedGapMinutes: Double = 0
    /// How much of the probe's log is in, while it downloads. nil once it's complete.
    @Published private(set) var downloadPercent: Int?
    /// The clock time of sample time 0, so the card can show clock times.
    @Published private(set) var startDate: Date?
    @Published private(set) var hasEnded = false

    @Published private(set) var cut: CutProfile
    /// The probe's name in this app, for notifications and the Live Activity.
    private(set) var name: String
    var target: Double { cut.target }

    /// nil until the probe's session is known.
    private var cook: ActiveCook? {
        didSet {
            guard let cook, cook != oldValue else { return }
            remember(cook)
            if hasEnded != cook.hasEnded { hasEnded = cook.hasEnded }
        }
    }
    private var tracker: CookTracker
    private var download = LogDownload()
    private var graphPointsChanged = false
    private var probeWasOut = false
    private var autosave = AutosaveSchedule()
    private var startEstimate = StartDateEstimate()
    private var subscriptions = Set<AnyCancellable>()

    private static let forecastHorizon: TimeInterval = 12 * 3600

    /// `cook` is what the app remembers about this probe, and `remember` keeps it.
    init(probe: Probe, parameters: KineticParameters, cut: CutProfile, name: String,
         cook: ActiveCook?, store: CookStore, remember: @escaping (ActiveCook) -> Void) {
        self.probe = probe
        self.name = name
        self.cut = cut
        self.cook = cook
        self.store = store
        self.remember = remember
        hasEnded = cook?.hasEnded ?? false
        tracker = CookTracker(parameters: parameters, start: cook?.start ?? 0, end: cook?.end)
        liveActivity = LiveActivityController(probeID: probe.storageID, probeName: name,
                                              isEnabled: !(cook?.hidesLiveActivity ?? false))
        liveActivity.onEnabledChange = { [weak self] enabled in
            self?.objectWillChange.send()
            self?.cook?.hidesLiveActivity = !enabled
        }

        // connect() keeps reconnecting and downloads the probe's stored log. If a
        // Booster or Display already passes on the readings, that isn't needed: the
        // SDK would connect and then disconnect again.
        if !probe.isRelayed { probe.connect() }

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

    // MARK: - Changes by the person

    func update(parameters: KineticParameters) {
        tracker.set(parameters: parameters)
        graphPointsChanged = true
        quietly { publish() }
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

    /// The person just changed a setting and can see the result, so don't alert for it.
    private func quietly(_ change: () -> Void) {
        alertsPaused = true
        change()
        alertsPaused = false
        if let summary { cook?.alerts.settle(summary) }
    }

    private var alertsPaused = false

    // MARK: - Start and end

    /// The saved cook this one is kept in.
    var recordID: UUID? { cook?.recordID }

    /// Stops counting and saves the cook with its rating. Returns the saved cook,
    /// or nil, and carries on, if it can't be saved.
    func end(name: String, doneness: Doneness?, juiciness: Juiciness?, notes: String) -> CookRecord? {
        guard var ended = cook, let newest = tracker.newestTime else { return nil }
        var record = currentRecord(for: ended)
        record.name = name
        record.doneness = doneness
        record.juiciness = juiciness
        record.notes = notes
        guard store.save(record) else { return nil }

        ended.end = newest
        ended.wasSaved = true
        cook = ended
        tracker.setWindow(start: ended.start, end: newest)
        graphPointsChanged = true
        publish()
        liveActivity.end()
        return record
    }

    /// Undoes `end`. What came in since then counts too.
    func continueCook() {
        guard let start = cook?.start else { return }
        cook?.end = nil
        tracker.setWindow(start: start, end: nil)
        graphPointsChanged = true
        quietly { publish() }
        liveActivity.resume()
    }

    /// The next cook, on a probe that hasn't been in its charger since the last one.
    func startNewCook() {
        guard let old = cook, let newest = tracker.newestTime else { return }
        begin(ActiveCook(sessionID: old.sessionID, start: newest))
        publish()
        liveActivity.resume()
    }

    private func begin(_ new: ActiveCook) {
        cook = new
        tracker.setWindow(start: new.start, end: nil)
        graphPointsChanged = true
        autosave = AutosaveSchedule()
        liveActivity.reset()
    }

    // MARK: - Ingest

    /// A Booster or Display went away. If it was the one passing on the readings,
    /// there's little time to act in the background, so don't wait for them to stop.
    func repeaterLost() {
        if probe.connectionState != .connected { probe.connect() }
    }

    func refresh() {
        probe.connectIfSilent()
        guard let log = probe.temperatureLogs.last else { return }

        if log.id != cook?.sessionID {
            // The probe was in its charger, so this is a new cook. Keep the old one.
            save(now: true)
            startEstimate = StartDateEstimate()
            startDate = nil
            download = LogDownload()
            tracker = CookTracker(parameters: tracker.parameters)
            begin(ActiveCook(sessionID: log.id))
        }

        let period = Double(log.sessionInformation.samplePeriod) / 1000
        let points = tracker.graphPoints.count
        let changed = tracker.update(points: log.dataPoints, sequence: \.sequenceNum) {
            probe.simulatedSample(for: $0) ?? Self.sample(from: $0, period: period)
        }
        let before = download
        if let newest = tracker.newestTime {
            download.update(percent: probe.percentOfLogsSynced, newestTime: newest)
        }
        guard changed || download != before else { return }
        if tracker.graphPoints.count != points || download != before { graphPointsChanged = true }
        publish()
        save()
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
        let last = tracker.integrator.lastSample
        downloadPercent = last == nil ? nil : download.percent
        summary = download.percent == nil ? tracker.integrator.summary(target: target) : nil
        if graphPoints.count != tracker.graphPoints.count || graphPointsChanged { graphPoints = tracker.graphPoints }
        if hasEnded, let last, let lastPoint = graphPoints.last, lastPoint.time < last.time {
            // The ended cook's card shows its last point, so that has to be the end.
            graphPoints.append(GraphPoint(sample: last, conversion: tracker.integrator.limitingConversion ?? 0))
        }
        if probeWasOut != tracker.integrator.probeIsOut {
            probeWasOut.toggle()
            graphPointsChanged = true // Hide the forecast, or bring it back.
        }
        updateCoreForecast()
        inMeatSensors = Set(last?.inMeatSensors ?? [])
        latestSample = last
        if let newest = tracker.newestTime {
            startEstimate.update(newestTime: newest)
            if startDate != startEstimate.date { startDate = startEstimate.date }
        }
        bridgedGapMinutes = tracker.integrator.bridgedGapSeconds / 60

        guard !hasEnded, let summary else { return }
        if !alertsPaused, let alert = cook?.alerts.check(summary) { send(alert) }
        liveActivity.update(with: summary, sample: last, points: graphPoints, forecast: coreForecast,
                            startDate: startDate, cutName: cut.name, fahrenheit: Units.usesFahrenheit)
    }

    /// About 100 points from now to the estimated done time. Empty when the
    /// target is reached, or when there is no estimate or it's too far off to
    /// mean much: drawn to scale, it would squeeze the cook so far into a sliver.
    private func updateCoreForecast() {
        guard graphPointsChanged else { return }
        graphPointsChanged = false
        guard !hasEnded, let s = summary, !s.reachedTarget, let eta = s.secondsToTarget,
              eta > 0, eta <= Self.forecastHorizon else {
            coreForecast = []
            return
        }
        coreForecast = tracker.integrator.coreForecast(for: eta, step: max(60, eta / 100))
    }

    private func send(_ alert: CookAlert) {
        let name = "\(cut.name), \(self.name)"
        switch alert {
        case .done(let conversion):
            Notifier.post(id: "done-\(probe.storageID)",
                          title: "Collagen target reached",
                          body: "\(name): \(Units.percent(conversion)) converted at the coldest sensor.")
        case .soon(let seconds):
            Notifier.post(id: "soon-\(probe.storageID)",
                          title: "Done in approximately \(Units.estimate(seconds))",
                          body: "\(name) is near the collagen target.")
        }
    }

    /// The latest readings for the cook card. nil once the cook has ended.
    var cardNow: CookGraphCard.Now? {
        guard !hasEnded, let sample = latestSample, let s = summary else { return nil }
        return CookGraphCard.Now(sample: sample, conversion: s.conversion, secondsToTarget: s.secondsToTarget,
                                 probeIsOut: s.probeIsOut, forecastWait: s.forecastWait)
    }

    // MARK: - Live Activity

    var liveActivityEnabled: Bool { liveActivity.isEnabled }

    func setLiveActivity(enabled: Bool) {
        liveActivity.setEnabled(enabled)
        if enabled { publish() }
    }

    func resumeLiveActivity() {
        guard !hasEnded else { return }
        liveActivity.resume()
    }

    // MARK: - Saving

    /// Keeps the cook on disk while it runs, so it isn't lost if nobody ends it.
    /// Every 5 minutes, or right away with `now`.
    func save(now: Bool = false) {
        guard var saving = cook, !tracker.samples.isEmpty,
              now || autosave.isDue() else { return }
        let existing = store.record(saving.recordID)
        // Someone who deletes the cook doesn't want it back.
        let deleted = saving.wasSaved && existing == nil
        // After a restart the log downloads again. Until then the saved cook has more.
        let isNews = tracker.samplesToSave.count > existing?.samples.count ?? 0
        if !saving.hasEnded { saving.lastSeen = Date() }
        if !deleted, isNews, tracker.isWorthSaving, store.save(currentRecord(for: saving)) {
            saving.wasSaved = true
        }
        autosave.saved()
        cook = saving
    }

    private func currentRecord(for cook: ActiveCook) -> CookRecord {
        let samples = tracker.samplesToSave
        guard var record = store.record(cook.recordID) else {
            lastDefaultName = defaultName
            return CookRecord(id: cook.recordID, date: Date(), name: defaultName, cutID: cut.id, samples: samples,
                              startDate: startDate)
        }
        if samples.count >= record.samples.count { record.samples = samples }
        record.startDate = startDate ?? record.startDate
        if !cook.hasEnded {
            record.date = Date()
            if record.cutID != cut.id {
                if record.name == lastDefaultName { record.name = defaultName }
                record.cutID = cut.id
            }
        }
        lastDefaultName = defaultName
        return record
    }

    /// To tell a name the app made up, which follows the cut, from one the person typed.
    private var lastDefaultName: String?

    private var defaultName: String {
        "\(cut.name) \((startDate ?? Date()).formatted(date: .abbreviated, time: .omitted))"
    }

    /// What the "Save cook" screen starts with. A continued cook has its earlier ratings.
    var draft: (name: String, doneness: Doneness?, juiciness: Juiciness?, notes: String) {
        let record = cook.flatMap { store.record($0.recordID) }
        let name = record.flatMap { $0.cutID == cut.id ? $0.name : nil } ?? defaultName
        return (name, record?.doneness, record?.juiciness, record?.notes ?? "")
    }
}
