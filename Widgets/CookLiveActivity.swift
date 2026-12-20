import ActivityKit
import SwiftUI
import WidgetKit

@main
struct CollagenWidgets: WidgetBundle {
    var body: some Widget {
        CookLiveActivity()
    }
}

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
                    Text(Units.percent(state.conversion))
                        .font(.title.weight(.semibold).monospacedDigit())
                        .foregroundStyle(state.tint)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    VStack(alignment: .trailing) {
                        Text(Units.temperature(state.coldestTemperature, fahrenheit: state.fahrenheit))
                            .font(.title3.monospacedDigit())
                        Text("coldest").font(.caption2).foregroundStyle(.secondary)
                    }
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: state.progress).tint(state.tint)
                        HStack {
                            Text("Target \(Units.percent(state.target))")
                            Spacer()
                            ETAText(state: state, isStale: context.isStale)
                        }
                        .font(.caption.monospacedDigit())
                    }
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
            HStack(alignment: .firstTextBaseline) {
                Image(systemName: state.reached ? "checkmark.circle.fill" : "flame.fill")
                    .foregroundStyle(state.tint)
                Text(Units.percent(state.conversion))
                    .font(.title.weight(.semibold).monospacedDigit())
                Text("collagen").foregroundStyle(.secondary)
                Spacer()
                ETAText(state: state, isStale: isStale).font(.headline.monospacedDigit())
            }
            ProgressView(value: state.progress).tint(state.tint)
            HStack {
                Text(state.cutName ?? "Probe \(name)").lineLimit(1)
                Spacer()
                Text("Coldest \(Units.temperature(state.coldestTemperature, fahrenheit: state.fahrenheit)) · target \(Units.percent(state.target))")
            }
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding()
        .foregroundStyle(.white)
    }
}

/// Counts down on its own between updates.
private struct ETAText: View {
    let state: CookActivityAttributes.ContentState
    let isStale: Bool

    var body: some View {
        if isStale {
            Text("Out of range").foregroundStyle(.secondary)
        } else if state.reached {
            Text("Done").foregroundStyle(.green)
        } else if let doneBy = state.doneBy, doneBy > Date() {
            // One Text, because a timer takes all the width it can get.
            Text("~\(Text(timerInterval: Date()...doneBy, countsDown: true))")
                .multilineTextAlignment(.trailing)
        } else {
            Text("—")
        }
    }
}

private extension CookActivityAttributes.ContentState {
    var tint: Color { reached ? .green : .orange }
}
