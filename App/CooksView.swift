import SwiftUI
import CollagenKinetics

struct CooksView: View {
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss

    private var suggestedTarget: Double? {
        Calibration.suggestedTarget(records: store.records, parameters: model.parameters)
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    if let t = suggestedTarget {
                        LabeledContent("Suggested target", value: Units.percent(t))
                        LabeledContent("Current target", value: Units.percent(model.target))
                        Button("Use suggested target") { model.target = t }
                            .disabled(abs(t - model.target) < 0.005)
                    } else {
                        Text("Rate cooks as tough, perfect or overdone to get a suggested target.")
                            .foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Calibration")
                }

                Section("Cooks") {
                    if store.records.isEmpty {
                        Text("No saved cooks yet.").foregroundStyle(.secondary)
                    }
                    ForEach(store.records) { record in
                        NavigationLink {
                            CookRecordView(record: record, store: store)
                        } label: {
                            CookRecordRow(record: record, parameters: model.parameters)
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
    let parameters: KineticParameters

    var body: some View {
        HStack {
            VStack(alignment: .leading) {
                Text(record.name).font(.headline)
                Text(record.date.formatted(date: .abbreviated, time: .shortened))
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

    var body: some View {
        Form {
            Picker("How did it eat?", selection: $record.doneness) {
                Text("Not rated").tag(Doneness?.none)
                Text("Tough").tag(Doneness?.some(.tough))
                Text("Perfect").tag(Doneness?.some(.perfect))
                Text("Overdone").tag(Doneness?.some(.overdone))
            }
            if let h = record.equivalentHours(parameters: model.parameters) {
                LabeledContent("Collagen dose", value: String(format: "%.1f h at 90 °C", h))
                LabeledContent("Converted", value: Units.percent(model.parameters.conversion(equivalentSeconds: h * 3600)))
            }
            Section("Notes") {
                TextField("Notes", text: $record.notes, axis: .vertical)
            }
            Section {
                ShareLink(item: record.csv, preview: SharePreview("\(record.name).csv")) {
                    Label("Export samples as CSV", systemImage: "square.and.arrow.up")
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
