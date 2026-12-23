import SwiftUI
import CombustionBLE
import CollagenKinetics

struct CookView: View {
    @ObservedObject var session: CookSession
    @ObservedObject private var probe: Probe
    @ObservedObject private var store: CookStore
    @ObservedObject private var bluetooth: BluetoothStatus
    @EnvironmentObject private var model: AppModel
    @AppStorage(Units.fahrenheitKey) private var useFahrenheit = Units.regionUsesFahrenheit
    @State private var showEndCook = false
    @State private var showNewCut = false

    init(session: CookSession, store: CookStore, bluetooth: BluetoothStatus) {
        self.session = session
        self.store = store
        self.bluetooth = bluetooth
        _probe = ObservedObject(wrappedValue: session.probe)
    }

    var body: some View {
        List {
            if let problem = bluetooth.problem, probe.connectionState != .connected {
                BluetoothNotice(problem: problem)
            }
            if let problem = store.problem {
                // Saving goes on in the background, so an alert could pop up at any time.
                Label(problem, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(.red)
            }
            cutSection
            graphCard
            probeSection
            endSection
        }
        .navigationTitle(model.name(for: probe))
        .navigationBarTitleDisplayMode(.inline)
        .onAppear { session.resumeLiveActivity() }
        .sheet(isPresented: $showEndCook) {
            EndCookView(session: session, store: store)
        }
        .sheet(isPresented: $showNewCut) {
            NewCutView(base: session.cut) { model.choose($0.id, for: session) }
        }
    }

    private var cutSection: some View {
        Section {
            if session.hasEnded {
                // Saved with its cut, which can still change in Cooks.
                LabeledContent("Cut", value: session.cut.name)
            } else {
                CutMenu(cuts: model.cuts, selectedID: session.cut.id,
                        choose: { model.choose($0, for: session) },
                        newCut: { showNewCut = true })
                    .equatable()
            }
            if let s = session.summary {
                EquivalentTimeRow(hours: s.equivalentHoursAtReference, parameters: model.parameters,
                                  fahrenheit: useFahrenheit)
                    .equatable()
            }
        }
    }

    /// The headline and the graph, in one card.
    private var graphCard: some View {
        Section {
            CookGraphCard(points: session.graphPoints, target: session.target,
                          forecast: session.coreForecast, now: now,
                          downloadPercent: session.downloadPercent, start: session.startDate,
                          fahrenheit: useFahrenheit)
        } footer: {
            Text("Touch and move along the graph to see the values at a time. The green area gets darker as the collagen converts. The dotted line and “Done in” use the temperature change during the last 20 minutes. After you move the meat, they are not reliable for approximately 20 minutes.")
        }
    }

    private var now: CookGraphCard.Now? {
        guard !session.hasEnded, let sample = session.latestSample, let s = session.summary else { return nil }
        return CookGraphCard.Now(sample: sample, conversion: s.conversion, secondsToTarget: s.secondsToTarget,
                                 probeIsOut: s.probeIsOut, forecastWait: s.forecastWait)
    }

    @ViewBuilder private var endSection: some View {
        if session.hasEnded {
            Section {
                Button("Start a new cook") { session.startNewCook() }
                Button("Continue this cook") { session.continueCook() }
            } footer: {
                Text("This cook has ended. It is saved in Cooks. A new cook also starts when you put the thermometer in its charger and remove it again.")
            }
        } else {
            Section {
                Button("End cook and rate it") { showEndCook = true }
                    .disabled(session.latestSample == nil)
            } footer: {
                Text("The app saves the cook every 5 minutes, after the meat is warm.")
            }
        }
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
            // The full label doesn't fit next to the info button.
            ConnectionRow(label: probe.isRelayed ? "Through MeatNet" : probe.connectionLabel, route: probe.route)
                .equatable()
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
            if !session.hasEnded {
                Toggle("Live Activity", isOn: Binding(
                    get: { session.liveActivityEnabled },
                    set: { session.setLiveActivity(enabled: $0) }))
            }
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

/// Name and rate the cook, then see its summary.
struct EndCookView: View {
    let session: CookSession
    let store: CookStore
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var doneness: Doneness?
    @State private var juiciness: Juiciness?
    @State private var notes: String
    @State private var saveFailed = false
    /// Once it's saved, the summary replaces the form: there's no way back to
    /// save it again.
    @State private var saved: CookRecord?

    init(session: CookSession, store: CookStore) {
        self.session = session
        self.store = store
        let draft = session.draft
        _name = State(initialValue: draft.name)
        _doneness = State(initialValue: draft.doneness)
        _juiciness = State(initialValue: draft.juiciness)
        _notes = State(initialValue: draft.notes)
    }

    var body: some View {
        NavigationStack {
            if let saved {
                CookRecordView(record: saved, store: store)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    }
                    .transition(.push(from: .trailing))
            } else {
                form.transition(.push(from: .trailing))
            }
        }
    }

    private var form: some View {
        Form {
            TextField("Name", text: $name)
            Section {
                RatingPickers(doneness: $doneness, juiciness: $juiciness)
            } footer: {
                Text("The app uses only the tenderness to suggest a target for \(session.cut.name). You can also rate this cook later in Cooks.")
            }
            Section("Notes") {
                TextField("Weight, grade, wrap, pit temp…", text: $notes, axis: .vertical)
            }
        }
        .navigationTitle("Save cook")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            ToolbarItem(placement: .confirmationAction) { Button("Save") { save() } }
        }
        .alert("The cook is not saved", isPresented: $saveFailed) {
        } message: {
            Text("Make sure that your iPhone has free storage. Then try again. The cook continues until you save it.")
        }
    }

    private func save() {
        guard let record = session.end(name: name, doneness: doneness, juiciness: juiciness, notes: notes) else {
            saveFailed = true
            return
        }
        withAnimation { saved = record }
    }
}
