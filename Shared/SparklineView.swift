import Charts
import SwiftUI

/// The core line with the area under it going from grey to green as the
/// collagen converts, the dotted forecast and a marker at the done time, like
/// the cook screen's graph. No axes: there is no room. For the Live Activity and
/// the first screen.
///
/// Equatable so the first screen's redraws, every couple of seconds, skip it.
struct SparklineView: View, Equatable {
    let graph: CookActivityAttributes.Sparkline
    let target: Double
    let fahrenheit: Bool
    /// Seconds after the probe left its charger when the target was reached.
    let reachedAfter: TimeInterval?
    /// The Live Activity is always dark, whatever the phone's appearance.
    var markerColor = Color.primary

    nonisolated static func == (a: SparklineView, b: SparklineView) -> Bool {
        a.graph == b.graph && a.target == b.target && a.fahrenheit == b.fahrenheit && a.reachedAfter == b.reachedAfter
    }

    private struct Point: Identifiable {
        let id: Int
        let hours: Double
        let value: Double
        let level: Int
    }

    var body: some View {
        let points = graph.minutes.indices.map { i in
            Point(id: i, hours: Double(graph.minutes[i]) / 60, value: display(graph.core[i]),
                  level: Self.level(percent: graph.percent[i], target: target))
        }
        let ahead = graph.forecastMinutes.indices.map { i in
            Point(id: i, hours: Double(graph.forecastMinutes[i]) / 60, value: display(graph.forecastCore[i]), level: 0)
        }
        let values = (points + ahead).map(\.value)
        let low = (values.min() ?? 0) - 5, high = (values.max() ?? 100) + 5
        let start = points.first?.hours ?? 0
        let end = max(points.last?.hours ?? 0, ahead.last?.hours ?? 0, start + 1.0 / 60)
        let doneHours = reachedAfter.map { $0 / 3600 } ?? ahead.last?.hours

        Chart {
            ForEach(Self.runs(points)) { run in
                ForEach(run.points) { p in
                    AreaMark(x: .value("Hours", p.hours), yStart: .value("Low", low), yEnd: .value("Core", p.value),
                             series: .value("Run", run.id))
                        .foregroundStyle(Self.shade(run.level))
                }
            }
            ForEach(points) { p in
                LineMark(x: .value("Hours", p.hours), y: .value("Core", p.value), series: .value("Line", "Core"))
                    .foregroundStyle(.blue)
            }
            ForEach(ahead) { p in
                LineMark(x: .value("Hours", p.hours), y: .value("Core", p.value), series: .value("Line", "Forecast"))
                    .foregroundStyle(.blue)
                    .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round, dash: [2, 4]))
            }
            if let doneHours {
                RuleMark(x: .value("Done", doneHours))
                    .foregroundStyle(markerColor.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: reachedAfter != nil ? [] : [4, 3]))
            }
        }
        .chartXScale(domain: start...end)
        .chartYScale(domain: low...high)
        .chartXAxis(.hidden)
        .chartYAxis(.hidden)
        .chartLegend(.hidden)
    }

    private func display(_ tenths: Int) -> Double {
        let celsius = Double(tenths) / 10
        return fahrenheit ? celsius * 9 / 5 + 32 : celsius
    }

    private static let levels = 10

    private static func level(percent: Int, target: Double) -> Int {
        Int((min(Double(percent) / 100 / max(target, 0.0001), 1) * Double(levels)).rounded())
    }

    private struct Run: Identifiable {
        let id: Int
        let level: Int
        var points: [Point]
    }

    /// Runs of one shade, each starting at the last point of the one before.
    private static func runs(_ points: [Point]) -> [Run] {
        var out: [Run] = []
        for p in points {
            if let last = out.last, last.level == p.level {
                out[out.count - 1].points.append(p)
            } else {
                let start = out.last?.points.last.map { [$0] } ?? []
                out.append(Run(id: out.count, level: p.level, points: start + [p]))
            }
        }
        return out
    }

    /// Grey before any conversion, green at the target.
    private static func shade(_ level: Int) -> Color {
        let f = Double(level) / Double(levels)
        return Color(red: 0.62 + (0.39 - 0.62) * f, green: 0.62 + (0.75 - 0.62) * f, blue: 0.62 + (0.13 - 0.62) * f)
            .opacity(0.15 + 0.45 * f)
    }
}
