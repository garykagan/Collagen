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
                    Text("Rate the tenderness of each cook as tough, perfect or overdone. The app then suggests a target for each cut.")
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

    private var rating: String {
        let ratings = [record.doneness?.rawValue, record.juiciness?.rawValue].compactMap { $0?.capitalized }
        return ratings.isEmpty ? "Not rated" : ratings.joined(separator: " · ")
    }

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
                Text(isRunning ? "In progress" : rating)
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
