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
            graphCard
            probeSection
            Section {
                Button("End cook and rate it") { showEndCook = true }
                    .disabled(session.summary == nil)
            }
        }
        .navigationTitle(model.name(for: probe))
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
            if let s = session.summary {
                LabeledContent("Collagen dose", value: String(format: "%.1f h at %@", s.equivalentHoursAtReference, referenceLabel))
            }
        }
    }

    private var referenceLabel: String {
        Units.temperature(model.parameters.referenceTemperature, fahrenheit: useFahrenheit)
    }

    /// The headline and the graph, in one card.
    private var graphCard: some View {
        Section {
            CookGraphCard(points: session.graphPoints, target: session.target,
                          forecast: session.coreForecast, now: now, start: session.startDate,
                          fahrenheit: useFahrenheit)
        } footer: {
            Text("Touch and move along the graph to see the values at a time. The green area gets darker as the collagen converts. The dotted line and “Done in” use the temperature change during the last 20 minutes. After you move the meat, they are not reliable for approximately 20 minutes.")
        }
    }

    private var now: CookGraphCard.Now? {
        guard let sample = session.latestSample, let s = session.summary else { return nil }
        return CookGraphCard.Now(sample: sample, conversion: s.conversion, secondsToTarget: s.secondsToTarget)
    }

    private var probeSection: some View {
        Section("Thermometer") {
            LabeledContent("Name") {
                TextField("Probe \(probe.name)", text: Binding(
                    get: { model.customName(for: probe) ?? "" },
                    set: { model.setName($0, for: probe) }))
                    .multilineTextAlignment(.trailing)
                    .submitLabel(.done)
            }
            LabeledContent("Serial number", value: probe.name)
            LabeledContent("Connection", value: probe.connectionState.label)
            if let deepest = session.inMeatSensors.max() {
                // The tip is T1 and the sensors are in a row, so the ones in the
                // meat are always T1 up to a point. Shows if the probe is deep enough.
                LabeledContent("In the meat", value: deepest == 0 ? "T1" : "T1–T\(deepest + 1)")
            }
            if session.bridgedGapMinutes > 0 {
                LabeledContent("Gaps filled by estimate", value: String(format: "%.0f min", session.bridgedGapMinutes))
                    .foregroundStyle(.secondary)
            }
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
