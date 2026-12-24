import SwiftUI
import CollagenKinetics

/// The cook's headline and graph in one card, like the Stocks app: a big
/// "% converted", a status line, the temperatures, then the graph. Touching
/// the graph makes the three lines show that time (or the forecast, after
/// "Now") until the finger lifts.
///
/// The card redraws with every sample, every couple of seconds; the graph in
/// it is `Equatable`, so it only redraws when a point is added (one a minute)
/// or the finger moves.
struct CookGraphCard: View {
    /// The latest readings during a cook, newer than the last graph point.
    struct Now: Equatable {
        let sample: ProbeSample
        let conversion: Double
        let secondsToTarget: TimeInterval?
        let probeIsOut: Bool
        /// Until there can be an estimate; 0 if that's not what it waits for.
        let forecastWait: TimeInterval
    }

    let points: [GraphPoint]
    let target: Double
    /// Empty for a saved cook, or when there is no estimate.
    var forecast: [TemperatureForecastPoint] = []
    /// nil for a saved cook, or one that has ended.
    var now: Now? = nil
    /// How much of the probe's log is in, while the phone downloads it. Until it's
    /// all there, the percent converted isn't known, so the card doesn't show one.
    var downloadPercent: Int? = nil
    /// The clock time of sample time 0. nil for cooks saved before it was kept,
    /// which show times since the probe left its charger instead.
    var start: Date? = nil
    let fahrenheit: Bool

    /// From the first reading to the end of the forecast. The probe may have
    /// been out of its charger for a while before the phone has its log.
    private func axis(for shown: [GraphPoint]) -> TimeAxis {
        let lower = shown.first?.hours ?? 0
        let upper = max(shown.last?.hours ?? 0, (forecast.last?.time ?? 0) / 3600, lower + 1.0 / 60)
        return TimeAxis(start: start, range: lower...upper)
    }

    @AppStorage("temperatureChartMode") private var mode: TemperatureChart.Mode = .overview
    @State private var selectedHours: Double?

    var body: some View {
        let shown = GraphPoint.thinned(points)
        let axis = axis(for: shown)
        let reading = downloadPercent == nil ? reading(at: selectedHours, in: shown) : nil
        // The same points as the graph, so the times match its markers.
        let reachedAt = shown.first { TargetRule.isReached($0.conversion, target: target) }

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center, spacing: 12) {
                Text(reading.map { Units.keepTogether(Units.percent($0.conversion)) } ?? "—")
                    .font(.system(size: 56, weight: .semibold, design: .rounded).monospacedDigit())
                    .lineLimit(1)
                    .fixedSize()
                    .contentTransition(.numericText())
                VStack(alignment: .leading, spacing: 2) {
                    Text("converted").font(.title3)
                    Text(Units.keepTogether("Target \(Units.percent(target))")).font(.subheadline)
                }
                .foregroundStyle(.secondary)
            }
            Text(statusLine(for: reading, reachedAt: reachedAt, axis: axis))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(reachedTarget && selectedHours == nil ? .green : .primary)
            Text(reading.map(temperatureLine) ?? "")
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let downloadPercent {
                downloadPlaceholder(percent: downloadPercent)
            } else if shown.count > 1 {
                Picker("Lines", selection: $mode) {
                    ForEach(TemperatureChart.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.top, 8)

                TemperatureChart(points: shown, target: target, forecast: forecast, mode: mode,
                                 fahrenheit: fahrenheit, axis: axis, selectedHours: selectedHours,
                                 select: $selectedHours)
                    .equatable()
            } else if now != nil || reading == nil {
                graphPlaceholder(hasReadings: reading != nil)
            }
        }
        .padding(.vertical, 4)
    }

    /// Where the graph goes until it has two points, a minute apart.
    private func graphPlaceholder(hasReadings: Bool) -> some View {
        placeholder(hasReadings ? "The graph starts after 1 minute of readings."
                                : "Keep your phone near the thermometer.") {
            ProgressView()
        }
    }

    private func downloadPlaceholder(percent: Int) -> some View {
        placeholder("Keep your phone near the thermometer.") {
            ProgressView(value: Double(percent), total: 100)
                .frame(maxWidth: 200)
        }
    }

    private func placeholder(_ text: String, @ViewBuilder progress: () -> some View) -> some View {
        VStack(spacing: 10) {
            progress()
            Text(text)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 160)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .padding(.top, 8)
    }

    // MARK: - Readout

    /// What the three lines at the top show.
    private struct Reading {
        let time: TimeInterval
        let conversion: Double
        /// nil for a forecast, which has only the core temperature.
        let sample: ProbeSample?
        let coreCelsius: Double?
        let isForecast: Bool
        let isLatest: Bool
    }

    /// The selected time, a forecast point after the last reading, or the latest reading.
    private func reading(at hours: Double?, in shown: [GraphPoint]) -> Reading? {
        let lastTime = now?.sample.time ?? shown.last?.time
        if let h = hours, let lastTime, h * 3600 > lastTime + 60,
           let f = forecast.min(by: { abs($0.time / 3600 - h) < abs($1.time / 3600 - h) }) {
            return Reading(time: f.time, conversion: f.conversion, sample: nil, coreCelsius: f.celsius,
                           isForecast: true, isLatest: false)
        }
        if let h = hours, let p = shown.min(by: { abs($0.hours - h) < abs($1.hours - h) }) {
            return Reading(time: p.time, conversion: p.conversion, sample: p.sample, coreCelsius: nil,
                           isForecast: false, isLatest: false)
        }
        if let now {
            return Reading(time: now.sample.time, conversion: now.conversion, sample: now.sample, coreCelsius: nil,
                           isForecast: false, isLatest: true)
        }
        return shown.last.map {
            Reading(time: $0.time, conversion: $0.conversion, sample: $0.sample, coreCelsius: nil,
                    isForecast: false, isLatest: true)
        }
    }

    private var reachedTarget: Bool {
        downloadPercent == nil && TargetRule.isReached(now?.conversion ?? points.last?.conversion ?? 0, target: target)
    }

    private func statusLine(for reading: Reading?, reachedAt: GraphPoint?, axis: TimeAxis) -> String {
        if let downloadPercent { return "Downloading earlier readings (\(downloadPercent) %)" }
        guard let reading else { return "Waiting for readings from the probe" }
        let time = axis.label(reading.time / 3600)
        if reading.isForecast { return "At \(time) (forecast)" }
        if !reading.isLatest { return "At \(time)" }
        return Self.status(now: now, reachedTarget: reachedTarget, reachedAt: reachedAt.map { axis.label($0.hours) },
                           endedAt: time)
    }

    /// The status line for the latest reading. The first screen shows it too.
    static func status(now: Now?, reachedTarget: Bool, reachedAt: String?, endedAt: String) -> String {
        if reachedTarget {
            return reachedAt.map { "Target reached at \($0)" } ?? "Target reached"
        }
        guard let now else { return "Ended at \(endedAt), below the target" }
        if now.probeIsOut { return "Paused until the thermometer is in the meat and the temperature is stable" }
        guard let eta = now.secondsToTarget else {
            // The forecast needs a few minutes of readings to see a trend.
            guard now.forecastWait > 0 else { return "No estimate yet" }
            return "Estimate in approximately \(Int((now.forecastWait / 60).rounded(.up))) min"
        }
        return done(in: eta, "Done")
    }

    /// "Done in approximately 1 hr, 40 min (at 6:05 PM)"
    static func done(in eta: TimeInterval, _ what: String) -> String {
        let estimate = "\(what) in approximately \(Units.estimate(eta))"
        // A clock time without a date is only clear within the next 12 hours.
        guard eta <= 12 * 3600 else { return estimate }
        let clock = Units.clock(Date.now.addingTimeInterval(eta))
        return "\(estimate) (at\u{00A0}\(clock))"
    }

    private func temperatureLine(for reading: Reading) -> String {
        let values: [(String, Double)]
        if let sample = reading.sample {
            values = TemperatureChart.values(for: sample, mode: mode)
        } else {
            values = reading.coreCelsius.map { [("Core", $0)] } ?? []
        }
        return Units.keepTogether(values.map { "\($0.0) \(Units.temperature($0.1, fahrenheit: fahrenheit))" }
            .joined(separator: " · "))
    }
}
