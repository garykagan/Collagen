import SwiftUI
import CollagenKinetics

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useFahrenheit") private var useFahrenheit = true

    @State private var activationEnergyKJ = 75.0
    @State private var rateAt90 = 0.17
    @State private var targetPercent = 50.0

    var body: some View {
        NavigationStack {
            Form {
                Toggle("Fahrenheit", isOn: $useFahrenheit)

                Section {
                    Stepper(value: $targetPercent, in: 5...99, step: 1) {
                        LabeledContent("Done at", value: String(format: "%.0f %% converted", targetPercent))
                    }
                } footer: {
                    Text("Rate a few cooks, then use the suggested target from the Cooks list.")
                }

                Section {
                    LabeledContent("Activation energy (kJ/mol)") {
                        TextField("kJ/mol", value: $activationEnergyKJ, format: .number.precision(.fractionLength(0...1)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    LabeledContent("Rate at 90 °C (per hour)") {
                        TextField("per hour", value: $rateAt90, format: .number.precision(.fractionLength(0...4)))
                            .keyboardType(.decimalPad).multilineTextAlignment(.trailing)
                    }
                    Button("Restore defaults") {
                        load(KineticParameters.default, target: AppModel.defaultTarget)
                    }
                } header: {
                    Text("Kinetics")
                } footer: {
                    Text("""
                    k(T) = k₉₀ · exp[−(Ea/R)(1/T − 1/363.15 K)], first order, integrated at every sensor in the meat.

                    The default rate fits ~80 % of collagen dissolved after 9.5 h at 90 °C in beef eye of round (Fareh, Massey University, 2018). The default Ea is the "rate doubles every ~10 °C" rule of thumb, not a brisket measurement.

                    For a fixed Ea, the rate and the target trade off exactly, so calibrating the target is enough. Ea changes how much hotter temperatures count, which only cooks at different pit temperatures can pin down.
                    """)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        if activationEnergyKJ > 0, rateAt90 > 0 {
                            model.parameters = KineticParameters(activationEnergy: activationEnergyKJ * 1000,
                                                                 referenceRatePerHour: rateAt90,
                                                                 referenceTemperature: 90)
                        }
                        model.target = targetPercent / 100
                        dismiss()
                    }
                }
            }
            .onAppear { load(model.parameters, target: model.target) }
        }
    }

    private func load(_ p: KineticParameters, target: Double) {
        activationEnergyKJ = p.activationEnergy / 1000
        rateAt90 = p.referenceRatePerHour
        targetPercent = (target * 100).rounded()
    }
}
