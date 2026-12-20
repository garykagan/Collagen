import SwiftUI
import Charts
import CombustionBLE
import CollagenKinetics

struct CookView: View {
    @ObservedObject var session: CookSession
    @ObservedObject private var probe: Probe
    @EnvironmentObject private var model: AppModel
    @AppStorage("useFahrenheit") private var useFahrenheit = true
    @State private var showEndCook = false
    @State private var showNewCut = false

    init(session: CookSession) {
        self.session = session
        _probe = ObservedObject(wrappedValue: session.probe)
    }

    var body: some View {
        List {
            cutSection
            headline
            sensors
            if session.graphPoints.count > 1 { temperatureChart }
            probeSection
            Section {
                Button("End cook and rate it") { showEndCook = true }
                    .disabled(session.summary == nil)
            }
        }
        .navigationTitle("Probe \(probe.name)")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { session.resumeLiveActivity() }
        .sheet(isPresented: $showEndCook) {
            EndCookView(session: session, store: model.store)
        }
        .sheet(isPresented: $showNewCut) {
            NewCutView(base: session.cut) { model.choose($0.id, for: session) }
        }
    }

    private var cutSection: some View {
        Section {
            CutMenu(cuts: model.cuts, selectedID: session.cut.id,
                    choose: { model.choose($0, for: session) },
                    newCut: { showNewCut = true })
                .equatable()
        }
    }

    private var referenceLabel: String {
        Units.temperature(model.parameters.referenceTemperature, fahrenheit: useFahrenheit)
    }

    @ViewBuilder private var headline: some View {
        Section {
            if let s = session.summary {
                VStack(alignment: .leading, spacing: 8) {
                    Text(Units.percent(s.conversion))
                        .font(.system(size: 64, weight: .semibold, design: .rounded).monospacedDigit())
                    Text("collagen converted at the coldest sensor")
                        .font(.subheadline).foregroundStyle(.secondary)
                    ProgressView(value: min(s.conversion / max(s.target, 0.0001), 1)) {
                        Text("Target \(Units.percent(s.target))").font(.caption)
                    }
                    .tint(s.reachedTarget ? .green : .orange)
                }
                .padding(.vertical, 4)

                LabeledContent("Done in") {
                    if s.reachedTarget {
                        Text("Done").foregroundStyle(.green)
                    } else if let eta = s.secondsToTarget {
                        Text("about " + Units.estimate(eta))
                    } else {
                        Text("—")
                    }
                }
                LabeledContent("Collagen dose", value: String(format: "%.1f h at %@", s.equivalentHoursAtReference, referenceLabel))
                LabeledContent("Coldest sensor",
                               value: "T\(s.limitingSensor + 1) · \(Units.temperature(s.limitingTemperature, fahrenheit: useFahrenheit))")
                if session.bridgedGapMinutes > 0 {
                    LabeledContent("Gaps filled by estimate", value: String(format: "%.0f min", session.bridgedGapMinutes))
                        .foregroundStyle(.secondary)
                }
            } else {
                Text("Waiting for the probe's log…").foregroundStyle(.secondary)
            }
        } footer: {
            Text("“Done in” uses the temperature change of each sensor during the last 20 minutes. It cannot know about a change of cooker. After you move the meat, the estimate is not reliable for approximately 20 minutes.")
        }
    }

    private var sensors: some View {
        Section("Sensors") {
            ForEach(0..<8, id: \.self) { i in
                let inMeat = session.inMeatSensors.contains(i)
                HStack {
                    Text("T\(i + 1)").font(.body.monospacedDigit()).frame(width: 32, alignment: .leading)
                    Text(Units.temperature(i < session.temperatures.count ? session.temperatures[i] : nil, fahrenheit: useFahrenheit))
                        .font(.body.monospacedDigit())
                        .frame(width: 72, alignment: .trailing)
                    Spacer()
                    if inMeat {
                        ProgressView(value: min(session.sensorConversions[i], 1)).frame(width: 90)
                        Text(Units.percent(session.sensorConversions[i]))
                            .font(.caption.monospacedDigit()).frame(width: 44, alignment: .trailing)
                    } else {
                        Text(i == 7 ? "ambient (handle)" : "not in the meat").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .opacity(inMeat ? 1 : 0.5)
            }
        }
    }

    private var temperatureChart: some View {
        Section {
            TemperatureChart(points: session.graphPoints, target: session.target,
                             forecast: session.coreForecast, isLive: true, fahrenheit: useFahrenheit)
                .equatable()
        } header: {
            Text("Temperatures and progress")
        } footer: {
            Text("The green area under the core line gets darker as the collagen converts. The dotted line is the forecast for the core. Touch and move along the graph to see the values at a time.")
        }
    }

    private var probeSection: some View {
        Section("Thermometer") {
            LabeledContent("Connection", value: probe.connectionState.label)
            if let synced = probe.percentOfLogsSynced {
                LabeledContent("Log downloaded", value: "\(synced) %")
            }
            Button(probe.maintainingConnection ? "Disconnect" : "Connect") {
                probe.maintainingConnection ? probe.disconnect() : probe.connect()
            }
            Toggle("Live Activity", isOn: Binding(
                get: { session.liveActivityEnabled },
                set: { session.setLiveActivity(enabled: $0) }))
        }
    }
}

/// Equatable so it skips the cook screen's redraws, every couple of seconds:
/// redrawing an open menu makes it drop taps.
private struct CutMenu: View, Equatable {
    let cuts: [CutProfile]
    let selectedID: String
    let choose: (String) -> Void
    let newCut: () -> Void

    nonisolated static func == (a: CutMenu, b: CutMenu) -> Bool {
        a.cuts == b.cuts && a.selectedID == b.selectedID
    }

    var body: some View {
        LabeledContent("Cut") {
            Menu {
                Picker("Cut", selection: Binding(get: { selectedID }, set: { choose($0) })) {
                    ForEach(cuts) { Text($0.name).tag($0.id) }
                }
                Divider()
                Button("New cut…", systemImage: "plus") { newCut() }
            } label: {
                HStack(spacing: 4) {
                    Text(cuts.first { $0.id == selectedID }?.name ?? "—")
                    Image(systemName: "chevron.up.chevron.down").imageScale(.small)
                }
            }
        }
    }
}

struct EndCookView: View {
    let session: CookSession
    @ObservedObject var store: CookStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var doneness: Doneness? = nil
    @State private var notes = ""

    init(session: CookSession, store: CookStore) {
        self.session = session
        self.store = store
        _name = State(initialValue: session.cut.name + " " + Date().formatted(date: .abbreviated, time: .omitted))
    }

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                Section {
                    Picker("Result", selection: $doneness) {
                        Text("Not rated").tag(Doneness?.none)
                        Text("Tough").tag(Doneness?.some(.tough))
                        Text("Perfect").tag(Doneness?.some(.perfect))
                        Text("Overdone").tag(Doneness?.some(.overdone))
                    }
                } footer: {
                    Text("The app uses rated cooks to suggest a target for \(session.cut.name). You can also rate this cook later in Cooks.")
                }
                Section("Notes") {
                    TextField("Weight, grade, wrap, pit temp…", text: $notes, axis: .vertical)
                }
            }
            .navigationTitle("Save cook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        store.save(session.makeRecord(name: name, doneness: doneness, notes: notes))
                        session.setLiveActivity(enabled: false)
                        dismiss()
                    }
                }
            }
        }
    }
}
