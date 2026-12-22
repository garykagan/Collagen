import ActivityKit
import UIKit
import CollagenKinetics

/// Runs one Live Activity per probe, updated from the app while BLE keeps it awake.
///
/// iOS ends any Live Activity after 8 hours, and only a foreground app can start
/// one. When the limit hits mid-cook, this posts a notification; tapping it opens
/// the app, which starts a fresh activity.
@MainActor
final class LiveActivityController {
    typealias State = CookActivityAttributes.ContentState

    private let probeID: String
    /// For the next activity. A started one keeps the name it started with.
    var probeName: String
    private var activity: Activity<CookActivityAttributes>?
    private var stateTask: Task<Void, Never>?
    private var latest: State?
    private var lastSent: State?
    private var lastSentAt = Date.distantPast
    private var endingOnPurpose = false

    /// Off once the person swipes the activity away or turns it off in the app.
    private(set) var isEnabled: Bool
    /// Tells the cook, which remembers it.
    var onEnabledChange: (Bool) -> Void = { _ in }

    private static let staleAfter: TimeInterval = 10 * 60
    private static let heartbeat: TimeInterval = 5 * 60

    init(probeID: String, probeName: String, isEnabled: Bool) {
        self.isEnabled = isEnabled
        self.probeID = probeID
        self.probeName = probeName
        // Adopt an activity left running from before the app was relaunched.
        if let existing = Activity<CookActivityAttributes>.activities.first(where: {
            $0.attributes.probeID == probeID && ($0.activityState == .active || $0.activityState == .stale)
        }) {
            activity = existing
            observe(existing)
        }
    }

    /// Shows the same as the cook screen's card: `points` and `forecast` are
    /// its graph, and `sample` is the latest reading.
    func update(with summary: CollagenSummary?, sample: ProbeSample?, points: [GraphPoint],
                forecast: [TemperatureForecastPoint], startDate: Date?, cutName: String, fahrenheit: Bool) {
        guard let s = summary else { return }
        let temperatures = Dictionary(uniqueKeysWithValues: sample.map {
            TemperatureChart.values(for: $0, mode: .overview)
        } ?? [])
        // The same points as the card's graph, so the times match.
        let reachedAt = GraphPoint.thinned(points).first { $0.conversion >= s.target }
        let state = State(conversion: s.conversion,
                          target: s.target,
                          doneBy: s.secondsToTarget.map { Date().addingTimeInterval($0) },
                          coldestTemperature: temperatures["Core"] ?? s.limitingTemperature,
                          fahrenheit: fahrenheit,
                          cutName: cutName,
                          surfaceTemperature: temperatures["Surface"],
                          ambientTemperature: temperatures["Ambient"],
                          reachedAfter: reachedAt?.time,
                          reachedAt: reachedAt.flatMap { p in startDate.map { $0.addingTimeInterval(p.time) } },
                          graph: Self.sparkline(points: points, forecast: forecast))
        latest = state
        guard isEnabled else { return }

        guard let activity, activity.activityState == .active || activity.activityState == .stale else {
            start()
            return
        }
        guard shouldSend(state) else { return }
        send(state, to: activity)
    }

    /// Call when the app comes to the foreground.
    func resume() {
        guard isEnabled, activity == nil else { return }
        start()
    }

    func setEnabled(_ enabled: Bool) {
        isEnabled = enabled
        onEnabledChange(enabled)
        enabled ? start() : end()
    }

    /// A new cook: turning the last one's activity off doesn't count for it. One
    /// that is still running carries on with the new cook, because the app may
    /// be in the background, where it can't start another.
    func reset() {
        isEnabled = true
        latest = nil
    }

    /// Ends the activity, leaving the final numbers on the Lock Screen for a while.
    func end() {
        guard let activity else { return }
        endingOnPurpose = true
        let content = latest.map { ActivityContent(state: $0, staleDate: nil) }
        Task { await activity.end(content, dismissalPolicy: .default) }
        self.activity = nil
        lastSent = nil
    }

    // MARK: - Private

    private static func sparkline(points: [GraphPoint], forecast: [TemperatureForecastPoint]) -> CookActivityAttributes.Sparkline? {
        typealias Sparkline = CookActivityAttributes.Sparkline
        let shown = Sparkline.evenlySpaced(points.compactMap { p in
            TemperatureChart.values(for: p.sample, mode: .overview).first { $0.0 == "Core" }.map { (p, $0.1) }
        }, count: Sparkline.maximumPoints)
        guard shown.count > 1 else { return nil }
        let ahead = Sparkline.evenlySpaced(forecast, count: Sparkline.maximumForecastPoints)
        return Sparkline(minutes: shown.map { Int(($0.0.time / 60).rounded()) },
                         core: shown.map { Int(($0.1 * 10).rounded()) },
                         percent: shown.map { Int(($0.0.conversion * 100).rounded()) },
                         forecastMinutes: ahead.map { Int(($0.time / 60).rounded()) },
                         forecastCore: ahead.map { Int(($0.celsius * 10).rounded()) })
    }

    private func start() {
        guard activity == nil,
              let state = latest,
              ActivityAuthorizationInfo().areActivitiesEnabled,
              UIApplication.shared.applicationState == .active else { return }
        do {
            let new = try Activity.request(
                attributes: CookActivityAttributes(probeID: probeID, probeName: probeName),
                content: ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter)),
                pushType: nil)
            activity = new
            endingOnPurpose = false
            lastSent = state
            lastSentAt = Date()
            observe(new)
        } catch {
            // Disabled in Settings, or too many activities. Try again next time.
        }
    }

    private func shouldSend(_ s: State) -> Bool {
        guard let last = lastSent else { return true }
        if last.reached != s.reached || last.fahrenheit != s.fahrenheit || last.cutName != s.cutName || abs(last.target - s.target) > 0.0001 { return true }
        if Int(last.conversion * 100) != Int(s.conversion * 100) { return true }
        switch (last.doneBy, s.doneBy) {
        // A far-off forecast wanders by minutes; only send moves that matter.
        case let (a?, b?) where abs(a.timeIntervalSince(b)) > max(120, b.timeIntervalSinceNow * 0.05): return true
        case (nil, .some), (.some, nil): return true
        default: break
        }
        // Keep pushing the stale date forward so "Out of range" only shows when data stops.
        return Date().timeIntervalSince(lastSentAt) > Self.heartbeat
    }

    /// Without an alert when the target is reached: the notification does that.
    private func send(_ state: State, to activity: Activity<CookActivityAttributes>) {
        lastSent = state
        lastSentAt = Date()
        let content = ActivityContent(state: state, staleDate: Date().addingTimeInterval(Self.staleAfter))
        Task { await activity.update(content) }
    }

    private func observe(_ activity: Activity<CookActivityAttributes>) {
        stateTask?.cancel()
        let id = activity.id
        stateTask = Task { [weak self] in
            for await state in activity.activityStateUpdates {
                self?.handle(state, activityID: id)
            }
        }
    }

    private func handle(_ state: ActivityState, activityID: String) {
        guard activity?.id == activityID else { return }
        switch state {
        case .dismissed:
            // Swiped away: respect that for the rest of this cook.
            isEnabled = false
            activity = nil
            onEnabledChange(false)
        case .ended:
            activity = nil
            if !endingOnPurpose, !(latest?.reached ?? false) {
                Notifier.post(id: "la-restart-\(probeID)",
                              title: "Live Activity stopped",
                              body: "iOS ends Live Activities after 8 hours. Open Collagen to start a new one.")
            }
        default:
            break
        }
    }
}
