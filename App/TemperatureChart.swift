import SwiftUI
import Charts
import CollagenKinetics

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
}
