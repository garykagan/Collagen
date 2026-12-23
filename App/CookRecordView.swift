import SwiftUI
import CollagenKinetics

/// One saved cook: its graph, rating and results, and what to change next time.
/// Opens from Cooks, and as the summary right after a cook ends.
struct CookRecordView: View {
    @State var record: CookRecord
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage(Units.fahrenheitKey) private var useFahrenheit = Units.regionUsesFahrenheit

    var body: some View {
        Form {
            if record.samples.count > 1 {
                Section {
                    CookGraphCard(points: GraphPoint.points(from: record.samples, parameters: model.parameters),
                                  target: model.cut(record.cutID).target, start: record.startDate,
                                  fahrenheit: useFahrenheit)
                } footer: {
                    Text("Touch and move along the graph to see the values at a time. The green area gets darker as the collagen converts.")
                }
            }
            if model.isRunning(record) {
                Text("This cook is in progress. To rate it, end it on the thermometer’s screen.")
                    .foregroundStyle(.secondary)
            } else {
                Section("Rating") {
                    Picker("Cut", selection: $record.cutID) {
                        if !model.cuts.contains(where: { $0.id == record.cutID }) {
                            Text("Deleted cut").tag(record.cutID)
                        }
                        ForEach(model.cuts) { Text($0.name).tag($0.id) }
                    }
                    RatingPickers(doneness: $record.doneness, juiciness: $record.juiciness)
                }
                NextCookSection(record: record, cut: model.cuts.first { $0.id == record.cutID }, records: store.records,
                                parameters: model.parameters, fahrenheit: useFahrenheit) {
                    model.setTarget($0, for: record.cutID)
                }
            }
            results
            Section("Notes") {
                TextField("Notes", text: $record.notes, axis: .vertical)
            }
            Section {
                ShareLink(item: CookCSV(record: record), preview: SharePreview(record.csvFileName)) {
                    Label("Export temperatures as CSV", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: record.cutID) { saveEdits() }
        .onChange(of: record.doneness) { saveEdits() }
        .onChange(of: record.juiciness) { saveEdits() }
        .onChange(of: scenePhase) { _, phase in if phase == .background { saveEdits() } }
        .onDisappear { saveEdits() }
    }

    @ViewBuilder private var results: some View {
        if let recorded = record.recordedTime {
            Section("Results") {
                LabeledContent("Time recorded", value: Units.duration(recorded))
                if let highest = record.highestCoreTemperature {
                    LabeledContent("Highest core temperature",
                                   value: Units.temperature(highest, fahrenheit: useFahrenheit))
                }
                if let h = record.equivalentHours(parameters: model.parameters) {
                    EquivalentTimeRow(hours: h, parameters: model.parameters, fahrenheit: useFahrenheit)
                }
            }
        }
    }

    /// Only what this screen edits: a running cook gets new samples meanwhile.
    private func saveEdits() {
        guard var saved = store.record(record.id) else { return }
        let before = saved
        if !model.isRunning(record) {
            saved.cutID = record.cutID
            saved.doneness = record.doneness
            saved.juiciness = record.juiciness
        }
        saved.notes = record.notes
        if saved != before { store.save(saved) }
    }
}
