import SwiftUI
import Charts
import CollagenKinetics

/// One point of the temperature graph: a sample and how much collagen had
/// converted by then.
struct GraphPoint: Equatable {
    let sample: ProbeSample
    /// Converted at the in-meat sensor with the least, 0…1, as in the headline.
    let conversion: Double
    var time: TimeInterval { sample.time }
    var hours: Double { sample.time / 3600 }

    /// Points for a saved cook, from its samples.
    static func points(from samples: [ProbeSample], parameters: KineticParameters) -> [GraphPoint] {
        var integrator = CollagenIntegrator(parameters: parameters)
        return samples.map { s in
            integrator.add(s)
            return GraphPoint(sample: s, conversion: integrator.limitingConversion ?? 0)
        }
    }
}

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
    }

    let points: [GraphPoint]
    let target: Double
    /// Empty for a saved cook, or when there is no estimate.
    var forecast: [TemperatureForecastPoint] = []
    /// nil for a saved cook.
    var now: Now? = nil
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
        let shown = TemperatureChart.thinned(points)
        let axis = axis(for: shown)
        let reading = reading(at: selectedHours, in: shown)
        // The same points as the graph, so the times match its markers.
        let reachedAt = shown.first { $0.conversion >= target }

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

            if shown.count > 1 {
                Picker("Lines", selection: $mode) {
                    ForEach(TemperatureChart.Mode.allCases) { Text($0.label).tag($0) }
                }
                .pickerStyle(.segmented)
                .padding(.top, 8)

                TemperatureChart(points: shown, target: target, forecast: forecast, mode: mode,
                                 fahrenheit: fahrenheit, axis: axis, selectedHours: selectedHours,
                                 select: $selectedHours)
                    .equatable()
            } else {
                graphPlaceholder(hasReadings: reading != nil)
            }
        }
        .padding(.vertical, 4)
    }

    /// Where the graph goes until it has two points, a minute apart.
    private func graphPlaceholder(hasReadings: Bool) -> some View {
        VStack(spacing: 10) {
            ProgressView()
            Text(hasReadings ? "The graph starts after 1 minute of readings."
                             : "Keep your phone near the thermometer.")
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

    private var reachedTarget: Bool { (now?.conversion ?? points.last?.conversion ?? 0) >= target }

    private func statusLine(for reading: Reading?, reachedAt: GraphPoint?, axis: TimeAxis) -> String {
        guard let reading else { return "Waiting for readings from the probe" }
        let time = axis.label(reading.time / 3600)
        if reading.isForecast { return "At \(time) (forecast)" }
        if !reading.isLatest { return "At \(time)" }
        if reachedTarget {
            return reachedAt.map { "Target reached at \(axis.label($0.hours))" } ?? "Target reached"
        }
        guard let now else { return "Ended at \(time), below the target" }
        guard let eta = now.secondsToTarget else {
            // The forecast needs a few minutes of readings to see a trend.
            let span = now.sample.time - (points.first?.time ?? now.sample.time)
            let wait = CollagenIntegrator.forecastWarmUp - span
            guard wait > 0 else { return "No estimate yet" }
            return "Estimate in approximately \(Int((wait / 60).rounded(.up))) min"
        }
        let estimate = "Done in approximately \(Units.estimate(eta))"
        // A clock time without a date is only clear within the next 12 hours.
        guard eta <= 12 * 3600 else { return estimate }
        let clock = Units.clock(Date.now.addingTimeInterval(eta))
        return "\(estimate) (at \(clock))"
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

/// Temperatures over time, like the graph in Combustion's app, with the
/// collagen progress on the same graph:
///
/// - "Overview" shows the core (coldest sensor in the meat), the surface
///   (outermost sensor in the meat) and the ambient temperature (T8, the handle).
///   The area under the core line goes from grey to green as collagen converts,
///   and a dotted line forecasts the core to the estimated done time.
/// - "All sensors" shows T1 to T8.
/// - Both show where the cook reached half the target and the target, or a
///   dashed marker at the estimated done time.
///
/// Equatable so it skips the card's redraws with every sample. `selectedHours`
/// is the selection as a value, for comparing; `select` sets it.
struct TemperatureChart: View, Equatable {
    let points: [GraphPoint]
    let target: Double
    let forecast: [TemperatureForecastPoint]
    let mode: Mode
    let fahrenheit: Bool
    let axis: TimeAxis
    let selectedHours: Double?
    let select: Binding<Double?>

    enum Mode: String, CaseIterable, Identifiable {
        case overview, all
        var id: Self { self }
        var label: String { self == .overview ? "Overview" : "All sensors" }
    }

    nonisolated static func == (a: TemperatureChart, b: TemperatureChart) -> Bool {
        a.mode == b.mode && a.fahrenheit == b.fahrenheit && a.target == b.target && a.axis == b.axis
            && a.selectedHours == b.selectedHours && a.forecast == b.forecast && a.points == b.points
    }

    /// More points than this don't show on a phone; they only slow the chart.
    private static let maximumPoints = 500

    var body: some View {
        let lines = points.flatMap { lines(for: $0) }
        let forecastShown = mode == .overview ? forecast : []
        let yDomain = Self.domain(lines.map(\.value) + forecastShown.map { display($0.celsius) })
        let startHours = axis.range.lowerBound
        let endHours = axis.range.upperBound

        Chart {
            if mode == .overview {
                ForEach(shades()) { shade in
                    ForEach(shade.points.indices, id: \.self) { i in
                        AreaMark(x: .value("Hours", shade.points[i].hours),
                                 yStart: .value("Temperature", yDomain.lowerBound),
                                 yEnd: .value("Temperature", shade.points[i].value),
                                 series: .value("Shade", shade.id))
                            .foregroundStyle(Self.shadeColor(shade.level))
                    }
                }
            }
            ForEach(lines) { p in
                LineMark(x: .value("Hours", p.hours),
                         y: .value("Temperature", p.value),
                         series: .value("Sensor", p.series))
                    .foregroundStyle(by: .value("Sensor", p.series))
            }
            ForEach(forecastShown, id: \.time) { p in
                LineMark(x: .value("Hours", p.time / 3600),
                         y: .value("Temperature", display(p.celsius)),
                         series: .value("Sensor", "Forecast"))
                    .foregroundStyle(Self.coreColor)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
            }
            if let now = forecastShown.first {
                PointMark(x: .value("Hours", now.time / 3600), y: .value("Temperature", display(now.celsius)))
                    .foregroundStyle(Self.coreColor)
                    .symbolSize(30)
                    .annotation(position: .bottom, spacing: 2) {
                        Text("Now").font(.caption2).foregroundStyle(.primary)
                    }
            }
            ForEach(markers()) { m in
                RuleMark(x: .value("Hours", m.hours))
                    .foregroundStyle(Color.secondary)
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: m.estimated ? [6, 4] : []))
                    .annotation(position: .leading, alignment: .top, spacing: 4,
                                overflowResolution: .init(x: .fit(to: .chart), y: .disabled)) {
                        Text(m.label).font(.caption2).foregroundStyle(.secondary)
                    }
            }
            if let h = selectedHours {
                RuleMark(x: .value("Hours", min(h, endHours)))
                    .foregroundStyle(Color.primary.opacity(0.5))
                    .lineStyle(StrokeStyle(lineWidth: 1))
            }
        }
        .chartForegroundStyleScale(domain: seriesNames, range: seriesColors)
        .chartXSelection(value: select)
        .chartXScale(domain: startHours...endHours)
        .chartXAxis { axis.marks() }
        .chartXAxisLabel {
            if axis.start == nil { Text("hours:minutes since the probe left its charger") }
        }
        .chartYAxisLabel(fahrenheit ? "°F" : "°C")
        .chartYScale(domain: yDomain)
        .frame(height: 260)
    }

    // MARK: - Lines

    private struct Point: Identifiable {
        let series: String
        let hours: Double
        let value: Double
        var id: String { "\(series) \(hours)" }
    }

    private static let coreColor = Color.blue

    private var seriesNames: [String] {
        mode == .overview ? ["Core", "Surface", "Ambient"] : (1...8).map { "T\($0)" }
    }

    private var seriesColors: [Color] {
        mode == .overview
            ? [Self.coreColor, .orange, .red]
            // Tip to handle: blue to red.
            : (0..<8).map { Color(hue: 0.62 - 0.62 * Double($0) / 7, saturation: 0.8, brightness: 0.85) }
    }

    /// The values to draw for one sample, in °C.
    static func values(for s: ProbeSample, mode: Mode) -> [(String, Double)] {
        let t = s.temperatures
        switch mode {
        case .overview:
            var out: [(String, Double)] = []
            if let core = core(s) { out.append(("Core", core)) }
            let inMeat = s.inMeatSensors.filter { $0 < t.count && t[$0].isFinite }
            if let outer = inMeat.max() { out.append(("Surface", t[outer])) }
            if t.count == 8, t[7].isFinite { out.append(("Ambient", t[7])) }
            return out
        case .all:
            return t.indices.filter { t[$0].isFinite }.map { ("T\($0 + 1)", t[$0]) }
        }
    }

    private static func core(_ s: ProbeSample) -> Double? {
        s.inMeatSensors.filter { $0 < s.temperatures.count && s.temperatures[$0].isFinite }
            .map { s.temperatures[$0] }.min()
    }

    private func lines(for p: GraphPoint) -> [Point] {
        Self.values(for: p.sample, mode: mode).map { Point(series: $0.0, hours: p.hours, value: display($0.1)) }
    }

    private func display(_ celsius: Double) -> Double {
        fahrenheit ? celsius * 9 / 5 + 32 : celsius
    }

    // MARK: - Progress

    /// A run of the area under the core line that has one shade. Each run starts
    /// at the last point of the run before it, so the area has no gaps.
    private struct Shade: Identifiable {
        let id: Int
        let level: Int
        var points: [(hours: Double, value: Double)]
    }

    private static let shadeLevels = 20

    private func shades() -> [Shade] {
        var out: [Shade] = []
        for p in points {
            guard let core = Self.core(p.sample) else { continue }
            let point = (hours: p.hours, value: display(core))
            let level = Int((min(p.conversion / max(target, 0.0001), 1) * Double(Self.shadeLevels)).rounded())
            if let last = out.last, last.level == level {
                out[out.count - 1].points.append(point)
            } else {
                let start = out.last?.points.last.map { [$0] } ?? []
                out.append(Shade(id: out.count, level: level, points: start + [point]))
            }
        }
        return out
    }

    /// Grey before any conversion, a darker green as it nears the target.
    private static func shadeColor(_ level: Int) -> Color {
        let f = Double(level) / Double(shadeLevels)
        return Color(red: 0.62 + (0.39 - 0.62) * f,
                     green: 0.62 + (0.60 - 0.62) * f,
                     blue: 0.62 + (0.13 - 0.62) * f)
            .opacity(0.10 + 0.35 * f)
    }

    private struct Marker: Identifiable {
        let hours: Double
        let label: String
        let estimated: Bool
        var id: String { label }
    }

    /// Where the cook reached half the target and the target. Before the target,
    /// a dashed marker at the forecast's end instead.
    private func markers() -> [Marker] {
        var out: [Marker] = []
        if let half = points.first(where: { $0.conversion >= target / 2 }) {
            out.append(Marker(hours: half.hours, label: Units.percent(target / 2), estimated: false))
        }
        if let done = points.first(where: { $0.conversion >= target }) {
            out.append(Marker(hours: done.hours, label: "Done " + axis.label(done.hours), estimated: false))
        } else if let end = forecast.last {
            let hours = end.time / 3600
            out.append(Marker(hours: hours, label: "Done ~" + axis.label(hours), estimated: true))
        }
        return out
    }

    // MARK: - Data

    /// Round limits with a little room, so the area has a floor to sit on.
    private static func domain(_ values: [Double]) -> ClosedRange<Double> {
        guard let lo = values.min(), let hi = values.max() else { return 0...100 }
        let low = ((lo - 5) / 10).rounded(.down) * 10
        let high = ((hi + 5) / 10).rounded(.up) * 10
        return low...max(high, low + 10)
    }

    static func thinned(_ points: [GraphPoint]) -> [GraphPoint] {
        guard points.count > maximumPoints, let last = points.last else { return points }
        let step = (points.count + maximumPoints - 1) / maximumPoints
        var out = stride(from: 0, to: points.count, by: step).map { points[$0] }
        if out.last != last { out.append(last) }
        return out
    }
}

/// Times on the graph and in the card. With the cook's start time they are
/// clock times (6:30 PM). Without it, for cooks saved before it was kept, they
/// are hours and minutes since the probe left its charger (2:30). Ticks fall on
/// round times either way.
///
/// When the graph crosses midnight, times also say their day: "11:30 PM
/// yesterday" in the card, and the weekday under the first tick of each new
/// day on the axis.
struct TimeAxis: Equatable {
    /// The clock time of sample time 0.
    let start: Date?
    /// What the graph shows, in hours since sample time 0.
    let range: ClosedRange<Double>
    var calendar = Calendar.current

    private func date(_ hours: Double) -> Date? { start?.addingTimeInterval(hours * 3600) }

    /// Whether the graph shows more than one calendar day.
    var crossesDays: Bool {
        guard let first = date(range.lowerBound), let last = date(range.upperBound) else { return false }
        return !calendar.isDate(first, inSameDayAs: last)
    }

    /// For the card: "6:12 PM", or "6:12 PM yesterday" on a cook that crosses midnight.
    func label(_ hours: Double, now: Date = .now) -> String {
        guard let d = date(hours) else { return Self.elapsed(hours) }
        return crossesDays ? Units.clock(d, now: now, calendar: calendar) : time(d)
    }

    private func time(_ d: Date) -> String {
        d.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone))
    }

    private static func elapsed(_ hours: Double) -> String {
        let minutes = Int((hours * 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }

    /// One tick's label: the time, and the weekday under the first tick of a new day.
    func tickLabel(at index: Int, of ticks: [Double]) -> (time: String, day: String?) {
        guard let d = date(ticks[index]) else { return (Self.elapsed(ticks[index]), nil) }
        let previous = index > 0 ? date(ticks[index - 1]) : date(range.lowerBound)
        let newDay = crossesDays && previous.map { !calendar.isDate($0, inSameDayAs: d) } ?? false
        return (time(d), newDay ? d.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.abbreviated)) : nil)
    }

    func marks() -> some AxisContent {
        let ticks = ticks()
        return AxisMarks(values: ticks) { value in
            AxisGridLine()
            AxisValueLabel {
                let label = tickLabel(at: value.index, of: ticks)
                VStack(alignment: .leading, spacing: 0) {
                    Text(label.time)
                    if let day = label.day { Text(day).fontWeight(.semibold) }
                }
            }
        }
    }

    /// At most about 4 ticks, so clock times have room.
    func ticks() -> [Double] {
        let (lower, upper) = (range.lowerBound, range.upperBound)
        let steps: [Double] = [1, 2, 5, 10, 15, 30, 60, 120, 180, 240, 360, 720]
        let step = (steps.first { (upper - lower) * 60 / $0 <= 4 } ?? 1440) * 60
        // Where time 0 falls past midnight, so clock ticks land on the hour.
        let offset = start.map { $0.timeIntervalSince(calendar.startOfDay(for: $0)) } ?? 0
        let first = ((lower * 3600 + offset) / step).rounded(.up) * step - offset
        return stride(from: first, through: upper * 3600, by: step).map { $0 / 3600 }
    }
}
