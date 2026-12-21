import SwiftUI
import CollagenKinetics

/// "Equal to: 4.2 h at 90 °C", with an info button that explains it.
///
/// Equatable so the cook screen's redraws, every couple of seconds, only
/// reach it when the shown value changes.
struct EquivalentTimeRow: View, Equatable {
    /// Hours at the reference temperature.
    let hours: Double
    let parameters: KineticParameters
    let fahrenheit: Bool

    @State private var showInfo = false

    nonisolated static func == (a: EquivalentTimeRow, b: EquivalentTimeRow) -> Bool {
        a.value == b.value && a.parameters == b.parameters && a.fahrenheit == b.fahrenheit
    }

    nonisolated private var value: String {
        String(format: "%.1f h at %@", hours, temperature(parameters.referenceTemperature))
    }

    var body: some View {
        LabeledContent {
            Text(value)
        } label: {
            HStack(spacing: 6) {
                Text("Equal to")
                Button {
                    showInfo = true
                } label: {
                    Image(systemName: "info.circle")
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("About this value")
                .popover(isPresented: $showInfo) {
                    info
                        .padding()
                        .frame(idealWidth: 320)
                        .presentationCompactAdaptation(.popover)
                }
            }
        }
    }

    private var info: some View {
        let ref = parameters.referenceTemperature
        let cooler = ref - 10
        let minutes = parameters.relativeRate(atCelsius: cooler) * 60
        return VStack(alignment: .leading, spacing: 10) {
            Text("Time at \(temperature(ref)) that gives the same collagen breakdown")
                .font(.headline)
            Text("Collagen breaks down faster when the meat is hotter. The app measures your cook at the coldest point in the meat. Then it changes the cook to the time at \(temperature(ref)) that gives the same breakdown.")
            Text("For example, 1 hour at \(temperature(cooler)) is equal to approximately \(Int(minutes.rounded())) minutes at \(temperature(ref)).")
            Text("Use this value to compare cooks. Cooks with the same value have the same collagen breakdown, but not always the same moisture or bark.")
                .foregroundStyle(.secondary)
        }
        .font(.subheadline)
        .fixedSize(horizontal: false, vertical: true)
    }

    nonisolated private func temperature(_ celsius: Double) -> String {
        fahrenheit ? String(format: "%.0f °F", celsius * 9 / 5 + 32) : String(format: "%.0f °C", celsius)
    }
}
