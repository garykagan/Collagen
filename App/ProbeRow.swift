import SwiftUI
import CombustionBLE
import CollagenKinetics

/// A probe on the first screen: its cook as a small copy of the cook screen's
/// card, or its temperatures if the app doesn't follow a cook on it yet.
struct ProbeRow: View {
    @ObservedObject var probe: Probe
    @EnvironmentObject private var model: AppModel

    var body: some View {
        // The probe publishes every few seconds, so a cook that resumes shows up here.
        if let session = model.currentSession(for: probe) {
            CookSummaryRow(session: session, probe: probe, name: model.name(for: probe))
        } else {
            IdleProbeRow(probe: probe, name: model.name(for: probe))
        }
    }
}

private struct CookSummaryRow: View {
    @ObservedObject var session: CookSession
    @ObservedObject var probe: Probe
    let name: String
    @AppStorage(Units.fahrenheitKey) private var useFahrenheit = Units.regionUsesFahrenheit

    private var conversion: Double? { session.summary?.conversion }
    private var reachedTarget: Bool { conversion.map { TargetRule.isReached($0, target: session.target) } ?? false }

    var body: some View {
        let reachedAt = reachedTarget ? session.graphPoints.first { TargetRule.isReached($0.conversion, target: session.target) } : nil

        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(name).font(.headline).layoutPriority(1)
                Spacer(minLength: 8)
                Text(session.cut.name).font(.subheadline).foregroundStyle(.secondary)
            }
            .lineLimit(1)
            HStack(spacing: 8) {
                Text(conversion.map { Units.keepTogether(Units.percent($0)) } ?? "—")
                    .font(.system(.largeTitle, design: .rounded, weight: .semibold).monospacedDigit())
                    .foregroundStyle(reachedTarget ? .green : .primary)
                    .fixedSize()
                VStack(alignment: .leading, spacing: 0) {
                    Text("converted")
                    Text(Units.keepTogether("Target \(Units.percent(session.target))"))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            Text(status(reachedAt: reachedAt))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(reachedTarget ? .green : .primary)
                .fixedSize(horizontal: false, vertical: true)
            if session.downloadPercent == nil,
               let graph = LiveActivityController.sparkline(points: session.graphPoints, forecast: session.coreForecast) {
                SparklineView(graph: graph, target: session.target, fahrenheit: useFahrenheit,
                              reachedAfter: reachedAt?.time)
                    .equatable()
                    .frame(height: 48)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            if let sample = session.latestSample {
                TemperaturesText(values: TemperatureChart.values(for: sample, mode: .overview), fahrenheit: useFahrenheit)
            }
            if probe.statusNotificationsStale {
                NoReadingsLabel()
            }
        }
        .padding(.vertical, 4)
    }

    private func status(reachedAt: GraphPoint?) -> String {
        if let percent = session.downloadPercent { return "Downloading earlier readings (\(percent) %)" }
        guard session.summary != nil else { return "Waiting for readings from the probe" }
        func label(_ time: TimeInterval) -> String {
            // The whole cook, so times on a cook that crosses midnight say their day.
            let hours = time / 3600
            let first = session.graphPoints.first?.hours ?? hours
            let last = session.graphPoints.last?.hours ?? hours
            return TimeAxis(start: session.startDate, range: first...max(first, last)).label(hours)
        }
        return CookGraphCard.status(now: session.cardNow, reachedTarget: reachedTarget,
                                    reachedAt: reachedAt.map { label($0.time) },
                                    endedAt: label(session.latestSample?.time ?? 0))
    }
}

private struct IdleProbeRow: View {
    @ObservedObject var probe: Probe
    let name: String
    @AppStorage(Units.fahrenheitKey) private var useFahrenheit = Units.regionUsesFahrenheit

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(name).font(.headline)
            TemperaturesText(values: probe.currentTemperatures, fahrenheit: useFahrenheit)
            if probe.statusNotificationsStale {
                NoReadingsLabel()
            } else {
                Text("Tap to follow a cook with this thermometer.")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
    }
}

/// "Core 190 °F · Surface 200 °F · Ambient 250 °F"
private struct TemperaturesText: View {
    let values: [(String, Double)]
    let fahrenheit: Bool

    var body: some View {
        if !values.isEmpty {
            Text(Units.keepTogether(values.map { "\($0.0) \(Units.temperature($0.1, fahrenheit: fahrenheit))" }
                .joined(separator: " · ")))
                .font(.footnote.monospacedDigit())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        }
    }
}

private struct NoReadingsLabel: View {
    var body: some View {
        // Not a Label: a list indents its text, and starts the row's separator there.
        HStack(spacing: 6) {
            BluetoothSlashIcon()
            Text("No new readings. Keep your phone near the thermometer.")
        }
        .font(.footnote)
        .foregroundStyle(.orange)
    }
}

/// With two or more cooks: when the last one is done, in words.
struct CookOverviewText: Equatable {
    let title: String
    let detail: String?

    /// nil for fewer than two cooks.
    @MainActor
    init?(probes: [Probe], model: AppModel) {
        guard let overview = CookOverview(probes.compactMap({ probe in
            guard let session = model.currentSession(for: probe), !session.hasEnded else { return nil }
            return CookOverview.Cook(name: model.name(for: probe),
                                     reachedTarget: session.summary?.reachedTarget ?? false,
                                     secondsToTarget: session.summary?.secondsToTarget)
        })) else { return nil }

        var details: [String] = []
        switch overview.status {
        case .allReached:
            title = "All \(overview.total) cooks reached the target"
        case .lastDone(let name, let seconds):
            title = CookGraphCard.done(in: seconds, "All done")
            details.append("Last: \(name)")
        case .noEstimate(let names):
            title = "No estimate yet for all cooks"
            details.append("Waiting for \(names.formatted(.list(type: .and)))")
        }
        if overview.reached > 0, overview.reached < overview.total {
            details.append("\(overview.reached) of \(overview.total) reached the target")
        }
        detail = details.isEmpty ? nil : details.joined(separator: " · ")
    }
}
