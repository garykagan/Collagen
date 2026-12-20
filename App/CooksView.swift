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
                                          parameters: model.parameters)
                        }
                    }
                    .onDelete { offsets in
                        offsets.map { store.records[$0] }.forEach(store.delete)
                    }
                }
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
                Text(record.doneness?.rawValue.capitalized ?? "Not rated")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}

private struct CookRecordView: View {
    @State var record: CookRecord
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @AppStorage("useFahrenheit") private var useFahrenheit = true

    var body: some View {
        Form {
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
            if let h = record.equivalentHours(parameters: model.parameters) {
                LabeledContent("Collagen dose", value: String(format: "%.1f h at %@", h, Units.temperature(model.parameters.referenceTemperature, fahrenheit: useFahrenheit)))
                LabeledContent("Converted", value: Units.percent(model.parameters.conversion(equivalentSeconds: h * 3600)))
            }
            if record.samples.count > 1 {
                Section {
                    TemperatureChart(points: GraphPoint.points(from: record.samples, parameters: model.parameters),
                                     target: model.cut(record.cutID).target, fahrenheit: useFahrenheit)
                } header: {
                    Text("Temperatures and progress")
                } footer: {
                    Text("The green area under the core line gets darker as the collagen converts. The markers show where the cook got to half the target and to the target.")
                }
            }
            Section("Notes") {
                TextField("Notes", text: $record.notes, axis: .vertical)
            }
            Section {
                ShareLink(item: record.csv, preview: SharePreview("\(record.name).csv")) {
                    Label("Export temperatures as CSV", systemImage: "square.and.arrow.up")
                }
            }
        }
        .navigationTitle(record.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { store.save(record) }
    }
}

extension CookRecord {
    /// time_s, T1…T8 in °C, number of sensors in the meat.
    var csv: String {
        var lines = ["time_s,T1,T2,T3,T4,T5,T6,T7,T8,in_meat_count"]
        for s in samples {
            let temps = s.temperatures.map { String(format: "%.2f", $0) }.joined(separator: ",")
            lines.append("\(Int(s.time)),\(temps),\(s.inMeatSensors.count)")
        }
        return lines.joined(separator: "\n")
    }
}
