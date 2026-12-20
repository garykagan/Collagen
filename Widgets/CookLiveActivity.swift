import ActivityKit
import Charts
import SwiftUI
import WidgetKit

@main
struct CollagenWidgets: WidgetBundle {
    var body: some Widget {
        CookLiveActivity()
    }
}

/// Matches the card at the top of the app's cook screen: the % converted with
/// the target, the done time, a small graph, and core, surface and ambient.
struct CookLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookActivityAttributes.self) { context in
            LockScreenView(state: context.state, name: context.attributes.probeName, isStale: context.isStale)
                .activityBackgroundTint(Color.black.opacity(0.7))
                .activitySystemActionForegroundColor(.orange)
        } dynamicIsland: { context in
            let state = context.state
            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    PercentView(state: state, size: 30)
                        .padding(.leading, 4)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    StatusView(state: state, isStale: context.isStale)
                        .padding(.trailing, 4)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let graph = state.graph {
                            SparklineView(graph: graph, state: state).frame(height: 40)
                        }
                        TemperatureLine(state: state, name: nil)
                    }
                    // Clear of the island's rounded corners.
                    .padding(.horizontal, 8)
                }
            } compactLeading: {
                Image(systemName: state.reached ? "checkmark.circle.fill" : "flame.fill")
                    .foregroundStyle(state.tint)
            } compactTrailing: {
                Text(Units.percent(state.conversion))
                    .monospacedDigit()
                    .foregroundStyle(state.tint)
            } minimal: {
                Gauge(value: state.progress) { EmptyView() }
                    .gaugeStyle(.accessoryCircularCapacity)
                    .tint(state.tint)
            }
            .keylineTint(.orange)
        }
    }
}

private struct LockScreenView: View {
    let state: CookActivityAttributes.ContentState
    let name: String
    let isStale: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .center) {
                PercentView(state: state, size: 40)
                Spacer()
                StatusView(state: state, isStale: isStale)
            }
            if let graph = state.graph {
                SparklineView(graph: graph, state: state).frame(height: 48)
            }
            TemperatureLine(state: state, name: state.cutName ?? name)
        }
        .padding()
        .foregroundStyle(.white)
    }
}

/// "42 %" with "converted" and the target beside it, as in the app.
private struct PercentView: View {
    let state: CookActivityAttributes.ContentState
    let size: CGFloat

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            Text(Units.keepTogether(Units.percent(state.conversion)))
                .font(.system(size: size, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(state.reached ? .green : .white)
                .lineLimit(1)
                .fixedSize()
            VStack(alignment: .leading, spacing: 0) {
                Text("converted")
                Text("Target \(Units.percent(state.target))")
            }
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
            .foregroundStyle(.secondary)
        }
    }
}

/// The done time, counting down on its own between updates, or when the
/// target was reached.
private struct StatusView: View {
    let state: CookActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        VStack(alignment: .trailing, spacing: 0) {
            if isStale {
                Text("Out of range").font(.headline).foregroundStyle(.secondary)
                Text("Keep your phone near").font(.caption).foregroundStyle(.secondary)
            } else if state.reached {
                Text("Target reached").font(.headline).foregroundStyle(.green)
                if let at = state.reachedAt {
                    Text("at \(Units.clock(at))")
                        .font(.caption).foregroundStyle(.secondary)
                } else if let after = state.reachedAfter {
                    Text("at \(Self.elapsed(after))").font(.caption).foregroundStyle(.secondary)
                }
            } else if let doneBy = state.doneBy, doneBy > Date() {
                // As in the app: a count-down and a clock time are only clear
                // within the next 12 hours. Further off, a rounded estimate.
                if doneBy.timeIntervalSinceNow <= 12 * 3600 {
                    // One Text, because a timer takes all the width it can get.
                    Text("Done in \(Text(timerInterval: Date()...doneBy, countsDown: true))")
                        .font(.headline.monospacedDigit())
                        .multilineTextAlignment(.trailing)
                    Text("at \(Units.clock(doneBy))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("Done in approximately").font(.caption).foregroundStyle(.secondary)
                    Text(Units.estimate(doneBy.timeIntervalSinceNow)).font(.headline)
                }
            } else {
                Text("No estimate yet").font(.headline).foregroundStyle(.secondary)
            }
        }
    }

    /// Hours:minutes since the probe left its charger, as on the app's graph.
    static func elapsed(_ seconds: TimeInterval) -> String {
        let minutes = Int((seconds / 60).rounded())
        return String(format: "%d:%02d", minutes / 60, minutes % 60)
    }
}

/// "Brisket · Core 190 °F · Surface 200 °F · Ambient 250 °F"
private struct TemperatureLine: View {
    let state: CookActivityAttributes.ContentState
    let name: String?

    var body: some View {
        let values = [("Core", Optional(state.coldestTemperature)),
                      ("Surface", state.surfaceTemperature),
                      ("Ambient", state.ambientTemperature)]
            .compactMap { label, celsius in
                celsius.map { "\(label) \(Units.temperature($0, fahrenheit: state.fahrenheit))" }
            }
        Text(Units.keepTogether(([name].compactMap { $0 } + values).joined(separator: " · ")))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

/// The core line with the area under it going from grey to green as the
/// collagen converts, the dotted forecast and a marker at the done time, like
/// the app's graph. No axes: there is no room.
private struct SparklineView: View {
    let graph: CookActivityAttributes.Sparkline
    let state: CookActivityAttributes.ContentState

    private struct Point: Identifiable {
        let id: Int
        let hours: Double
        let value: Double
        let level: Int
    }

    var body: some View {
        let points = graph.minutes.indices.map { i in
            Point(id: i, hours: Double(graph.minutes[i]) / 60, value: display(graph.core[i]),
                  level: Self.level(percent: graph.percent[i], target: state.target))
        }
        let ahead = graph.forecastMinutes.indices.map { i in
            Point(id: i, hours: Double(graph.forecastMinutes[i]) / 60, value: display(graph.forecastCore[i]), level: 0)
        }
        let values = (points + ahead).map(\.value)
        let low = (values.min() ?? 0) - 5, high = (values.max() ?? 100) + 5
        let start = points.first?.hours ?? 0
        let end = max(points.last?.hours ?? 0, ahead.last?.hours ?? 0, start + 1.0 / 60)
        let doneHours = state.reachedAfter.map { $0 / 3600 } ?? ahead.last?.hours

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
                    .foregroundStyle(.white.opacity(0.6))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: state.reached ? [] : [4, 3]))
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
        return state.fahrenheit ? celsius * 9 / 5 + 32 : celsius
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

private extension CookActivityAttributes.ContentState {
    var tint: Color { reached ? .green : .orange }
}
