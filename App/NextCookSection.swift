import SwiftUI
import CollagenKinetics

/// "Next time": what to change after a rated cook. Nothing changes until the
/// person taps the button.
///
/// Equatable because it reads every rated cook, which is too slow to do again
/// for each letter typed in the notes.
struct NextCookSection: View, Equatable {
    let record: CookRecord
    /// nil when the cut was deleted.
    let cut: CutProfile?
    let records: [CookRecord]
    let parameters: KineticParameters
    let fahrenheit: Bool
    let setTarget: (Double) -> Void

    nonisolated static func == (a: NextCookSection, b: NextCookSection) -> Bool {
        a.record.id == b.record.id && a.record.cutID == b.record.cutID && a.record.doneness == b.record.doneness
            && a.record.juiciness == b.record.juiciness && a.cut == b.cut && a.records == b.records
            && a.parameters == b.parameters && a.fahrenheit == b.fahrenheit
    }

    var body: some View {
        if let next = NextCook(after: record, cut: cut ?? .brisket, records: records, parameters: parameters),
           (cut != nil && next.target != nil) || next.moisture != nil {
            Section {
                if let cut, let suggestion = next.target {
                    target(suggestion, for: cut)
                }
                if let moisture = next.moisture {
                    Text(text(for: moisture))
                }
            } header: {
                Text("Next time")
            } footer: {
                if cut != nil, next.target?.isFirstGuess == true {
                    Text("This target is a first estimate. When you rate a cook as perfect, the app uses that cook to suggest a target.")
                }
            }
        }
    }

    @ViewBuilder
    private func target(_ suggestion: TargetSuggestion, for cut: CutProfile) -> some View {
        let new = Units.percent(suggestion.target)
        if suggestion.matches(cut.target) {
            Text(keepText(for: cut))
        } else {
            LabeledContent("Suggested target", value: new)
            Button(Units.keepTogether("Use \(new) for \(cut.name)")) { setTarget(suggestion.target) }
        }
    }

    /// For when the cut already has the suggested target.
    private func keepText(for cut: CutProfile) -> String {
        let target = Units.percent(cut.target)
        let reached = record.conversion(parameters: parameters) ?? 0
        let text: String
        if record.doneness == .tough, !TargetRule.isReached(reached, target: cut.target) {
            text = "This cook stopped before the target of \(target). Next time, continue to the target."
        } else if record.doneness == .overdone, reached > cut.target + 0.005 {
            text = "This cook continued after the target of \(target). Next time, stop at the target."
        } else {
            text = "Keep the target of \(target)."
        }
        return Units.keepTogether(text)
    }

    private func text(for moisture: NextCook.Moisture) -> String {
        switch moisture {
        case .cookCooler(let core, let timeFactor):
            let more = Units.percent(((timeFactor - 1) * 10).rounded() / 10)
            // A rule of thumb, so no decimals in Celsius either.
            let limit = fahrenheit ? Units.temperature(core, fahrenheit: true) : String(format: "%.0f °C", core)
            return Units.keepTogether("For juicier meat, decrease the temperature of the cooker. Keep the core at or below \(limit). The hot part of the cook then takes approximately \(more) more time.")
        case .changeTargetFirst:
            return "Overdone meat is frequently dry. First, change only the target."
        case .notFromHeat:
            return "The core did not get very hot. Meat can also become dry if it is lean, if you heat it again, or if you cut it too soon."
        }
    }
}
