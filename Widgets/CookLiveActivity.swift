import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CollagenWidgets: WidgetBundle {
    var body: some Widget {
        CookLiveActivity()
    }
}

/// The probe's name and the cut, so two probes can be told apart, then the same as
/// the card at the top of the app's cook screen: the % converted with the target, the done time, a small graph, and core, surface and ambient.
struct CookLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: CookActivityAttributes.self) { context in
            LockScreenView(state: context.state, name: context.attributes.probeName, isStale: context.isStale)
                .widgetURL(context.attributes.url)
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
                        TitleLine(state: state, startName: context.attributes.probeName)
                        if let graph = state.graph {
                            SparklineView(graph: graph, target: state.target, fahrenheit: state.fahrenheit,
                              reachedAfter: state.reached ? state.reachedAfter : nil, markerColor: .white).frame(height: 32)
                        }
                        TemperatureLine(state: state)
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
            .widgetURL(context.attributes.url)
            .keylineTint(.orange)
        }
    }
}

private struct LockScreenView: View {
    let state: CookActivityAttributes.ContentState
    let name: String
    let isStale: Bool

    var body: some View {
        // iOS cuts off anything over 160 points high.
        VStack(alignment: .leading, spacing: 5) {
            TitleLine(state: state, startName: name)
            HStack(alignment: .center) {
                PercentView(state: state, size: 40)
                Spacer()
                StatusView(state: state, isStale: isStale)
            }
            if let graph = state.graph {
                SparklineView(graph: graph, target: state.target, fahrenheit: state.fahrenheit,
                              reachedAfter: state.reached ? state.reachedAfter : nil, markerColor: .white).frame(height: 36)
            }
            TemperatureLine(state: state)
        }
        .padding(.horizontal)
        .padding(.vertical, 12)
        .foregroundStyle(.white)
    }
}

/// The probe's name, with the cut at the other end. If both don't fit, the cut
/// is shortened first.
private struct TitleLine: View {
    let state: CookActivityAttributes.ContentState
    /// For an activity from before the state had the name.
    let startName: String

    var body: some View {
        HStack(spacing: 8) {
            Text(state.probeName ?? startName).fontWeight(.semibold).layoutPriority(1)
            Spacer(minLength: 0)
            if let cut = state.cutName {
                Text(cut).foregroundStyle(.secondary)
            }
        }
        .font(.caption)
        .lineLimit(1)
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
                        // The Dynamic Island has less room than the Lock Screen.
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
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

/// "Core 190 °F · Surface 200 °F · Ambient 250 °F"
private struct TemperatureLine: View {
    let state: CookActivityAttributes.ContentState

    var body: some View {
        let values = [("Core", Optional(state.coldestTemperature)),
                      ("Surface", state.surfaceTemperature),
                      ("Ambient", state.ambientTemperature)]
            .compactMap { label, celsius in
                celsius.map { "\(label) \(Units.temperature($0, fahrenheit: state.fahrenheit))" }
            }
        Text(Units.keepTogether(values.joined(separator: " · ")))
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }
}

private extension CookActivityAttributes.ContentState {
    var tint: Color { reached ? .green : .orange }
}
