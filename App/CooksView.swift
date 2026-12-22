import SwiftUI
import CollagenKinetics

struct CooksView: View {
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink("Cuts and targets") { CutsView(store: store) }
                } footer: {
                    Text("Rate each cook as tough, perfect or overdone. The app then suggests a target for each cut.")
                }

                Section("Cooks") {
                    if store.records.isEmpty {
                        Text("No saved cooks yet.").foregroundStyle(.secondary)
                    }
                    ForEach(store.records) { record in
                        NavigationLink {
                            CookRecordView(record: record, store: store)
                        } label: {
                            CookRecordRow(record: record, cutName: model.cuts.first { $0.id == record.cutID }?.name,
                                          isRunning: model.isRunning(record), parameters: model.parameters)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { store.records[$0] }.forEach(store.delete)
                    }
                }
            }
            .alert("Cook not changed", isPresented: Binding(get: { store.problem != nil },
                                                            set: { if !$0 { store.problem = nil } })) {
            } message: {
                Text(store.problem ?? "")
            }
            .navigationTitle("Cooks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }
}

private struct CookRecordRow: View {
    let record: CookRecord
    let cutName: String?
    let isRunning: Bool
    let parameters: KineticParameters

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(record.name).font(.headline)
                Text("\(cutName ?? "Deleted cut") · \(record.date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing) {
                Text(record.conversion(parameters: parameters).map(Units.percent) ?? "—").monospacedDigit()
                Text(isRunning ? "In progress" : record.doneness?.rawValue.capitalized ?? "Not rated")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CookRecordView: View {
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
                Picker("Cut", selection: $record.cutID) {
                    if !model.cuts.contains(where: { $0.id == record.cutID }) {
                        Text("Deleted cut").tag(record.cutID)
                    }
                    ForEach(model.cuts) { Text($0.name).tag($0.id) }
                }
                Picker("Result", selection: $record.doneness) {
                    Text("Not rated").tag(Doneness?.none)
                    Text("Tough").tag(Doneness?.some(.tough))
                    Text("Perfect").tag(Doneness?.some(.perfect))
                    Text("Overdone").tag(Doneness?.some(.overdone))
                }
            }
            if let h = record.equivalentHours(parameters: model.parameters) {
                EquivalentTimeRow(hours: h, parameters: model.parameters, fahrenheit: useFahrenheit)
            }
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
        .onChange(of: scenePhase) { _, phase in if phase == .background { saveEdits() } }
        .onDisappear { saveEdits() }
    }

    /// Only what this screen edits: a running cook gets new samples meanwhile.
    private func saveEdits() {
        guard var saved = store.record(record.id) else { return }
        let before = saved
        if !model.isRunning(record) {
            saved.cutID = record.cutID
            saved.doneness = record.doneness
        }
        saved.notes = record.notes
        if saved != before { store.save(saved) }
    }
}
