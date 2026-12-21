import SwiftUI
import CollagenKinetics

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @AppStorage("useFahrenheit") private var useFahrenheit = true

    @State private var activationEnergyKJ = 75.0
    @State private var rateAt90 = 0.17

    var body: some View {
        NavigationStack {
            Form {
                Picker("Temperature", selection: $useFahrenheit) {
                    Text("Fahrenheit").tag(true)
                    Text("Celsius").tag(false)
                }

                Section {
                    LabeledContent("Rate at 90 °C") {
                        ValueField(value: $rateAt90, fractionDigits: 4, unit: "per hour")
                    }
                    LabeledContent("Activation energy") {
                        ValueField(value: $activationEnergyKJ, fractionDigits: 1, unit: "kJ/mol")
                    }
                    Button("Restore defaults") {
                        load(KineticParameters.default)
                    }
                } header: {
                    Text("Conversion speed")
                } footer: {
                    Text("""
                    These two values set how fast collagen changes to gelatin. The app uses them for all cuts.

                    Rate at 90\u{00A0}°C (194\u{00A0}°F): The default value comes from a study of beef eye of round. In that study, approximately 80\u{00A0}% of the collagen dissolved after 9.5 hours at 90\u{00A0}°C (Fareh, Massey University, 2018).

                    Activation energy: This value sets how much faster the change is at higher temperatures. With the default value, the rate doubles for each 10\u{00A0}°C (18\u{00A0}°F) of increase. This is an estimate. It is not a measurement of brisket.

                    Usually, do not change these values. Rate your cooks instead. The app then suggests a target for each cut (Cooks > Cuts and targets). A change to the rate has the same effect as a change to all the targets. Only cooks at different cooker temperatures can show the correct activation energy.

                    Formula: k(T) = k₉₀ · exp[−(Ea/R)(1/T − 1/363.15 K)]. It is first order, and the app calculates it at each sensor in the meat.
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
                        dismiss()
                    }
                }
            }
            .onAppear { load(model.parameters) }
        }
    }

    private func load(_ p: KineticParameters) {
        activationEnergyKJ = p.activationEnergy / 1000
        rateAt90 = p.referenceRatePerHour
    }
}

/// A number field with its unit after it, so the row's label has room.
private struct ValueField: View {
    @Binding var value: Double
    let fractionDigits: Int
    let unit: String

    var body: some View {
        HStack(spacing: 4) {
            TextField(unit, value: $value, format: .number.precision(.fractionLength(0...fractionDigits)))
                .keyboardType(.decimalPad)
                .multilineTextAlignment(.trailing)
                .frame(maxWidth: 80)
            Text(unit).foregroundStyle(.secondary)
        }
    }
}
