import SwiftUI
import CollagenKinetics

/// Every cut with its target. Changes here save straight away.
struct CutsView: View {
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @State private var showNewCut = false

    var body: some View {
        List {
            Section {
                ForEach(model.cuts) { cut in
                    NavigationLink {
                        CutView(cut: cut, store: store)
                    } label: {
                        LabeledContent(cut.name, value: Units.percent(cut.target))
                    }
                }
            } footer: {
                Text("Each percentage is the quantity of collagen that must change before the cut is done. The default targets are estimates. Rate your cooks to get better targets.")
            }
            Button("New cut…") { showNewCut = true }
        }
        .navigationTitle("Cuts and targets")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(isPresented: $showNewCut) { NewCutView(base: .brisket) }
    }
}

private struct CutView: View {
    let cut: CutProfile
    @ObservedObject var store: CookStore
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var showCopy = false
    @State private var confirmDelete = false

    init(cut: CutProfile, store: CookStore) {
        self.cut = cut
        self.store = store
        _name = State(initialValue: cut.name)
    }

    /// The live copy: `cut` is the one this screen was opened with.
    private var current: CutProfile { model.cuts.first { $0.id == cut.id } ?? cut }

    private var suggestion: TargetSuggestion? {
        Calibration.suggestion(for: current, records: store.records, parameters: model.parameters)
    }

    var body: some View {
        Form {
            if cut.builtIn == nil {
                Section {
                    TextField("Name", text: $name)
                } footer: {
                    if !model.isAvailable(name: name, for: cut.id) {
                        Text("Use a name that no other cut has. Until you do, the name stays “\(current.name)”.")
                    }
                }
            }

            Section {
                TargetStepper(target: Binding(get: { current.target }, set: { model.setTarget($0, for: cut.id) }))
                if let original = cut.builtIn, abs(original.target - current.target) > 0.0001 {
                    Button("Reset to \(Units.percent(original.target))") { model.setTarget(original.target, for: cut.id) }
                }
            } footer: {
                Text("“Done” means tender. It does not mean safe to eat. Always check the safe temperature separately, especially for poultry.")
            }

            Section {
                if let suggestion {
                    LabeledContent("Suggested target", value: Units.percent(suggestion.target))
                    Button("Use suggested target") { model.setTarget(suggestion.target, for: cut.id) }
                        .disabled(suggestion.matches(current.target))
                } else {
                    Text("Rate the tenderness of cooks of this cut as tough, perfect or overdone. The app then suggests a target.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                Text("From your ratings")
            } footer: {
                Text(suggestion?.isFirstGuess == true
                    ? "The app uses only the cooks of this cut. This target is a first estimate, until you rate a cook as perfect."
                    : "The app uses only the cooks of this cut.")
            }

            Section {
                Button("New cut based on this…") { showCopy = true }
                if cut.builtIn == nil {
                    Button("Delete cut", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .navigationTitle(current.name)
        .navigationBarTitleDisplayMode(.inline)
        .onDisappear { model.rename(cut.id, to: name) }
        .sheet(isPresented: $showCopy) { NewCutView(base: current) }
        .confirmationDialog("Delete \(current.name)?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete cut", role: .destructive) {
                model.deleteCut(cut.id)
                dismiss()
            }
        } message: {
            Text("The app keeps its saved cooks, but does not use them for targets. A current cook with this cut changes to Brisket.")
        }
    }
}

/// Makes a custom cut, starting from an existing one's target.
struct NewCutView: View {
    var onCreate: (CutProfile) -> Void = { _ in }
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var baseID: String
    @State private var target: Double

    init(base: CutProfile, onCreate: @escaping (CutProfile) -> Void = { _ in }) {
        self.onCreate = onCreate
        _baseID = State(initialValue: base.id)
        _target = State(initialValue: base.target)
    }

    private var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name, e.g. Goat shoulder", text: $name)
                } footer: {
                    if !trimmedName.isEmpty, !model.isAvailable(name: name) {
                        Text("A cut with that name already exists.")
                    }
                }
                Section {
                    Picker("Based on", selection: $baseID) {
                        ForEach(model.cuts) { Text($0.name).tag($0.id) }
                    }
                    TargetStepper(target: $target)
                } footer: {
                    Text("The new cut starts with the target of that cut. After that, only its own ratings change its suggested target.\n\nUse this for tough cuts that you cook slowly until they are tender. “Done” does not mean safe to eat. Always check the safe temperature separately, especially for poultry.")
                }
            }
            .onChange(of: baseID) { _, id in
                if let base = model.cuts.first(where: { $0.id == id }) { target = base.target }
            }
            .navigationTitle("New cut")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        let cut = CutProfile(name: trimmedName, target: target)
                        model.add(cut)
                        onCreate(cut)
                        dismiss()
                    }
                    .disabled(!model.isAvailable(name: name))
                }
            }
        }
    }
}

private struct TargetStepper: View {
    @Binding var target: Double

    var body: some View {
        // Whole percents, also when a suggested target landed between two.
        Stepper(value: Binding(get: { (target * 100).rounded() }, set: { target = $0 / 100 }), in: 5...99, step: 1) {
            LabeledContent("Done at", value: "\(Units.percent(target)) converted")
        }
    }
}
