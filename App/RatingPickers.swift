import SwiftUI
import CollagenKinetics

/// How the meat turned out, for a cook that is ending or a saved one.
struct RatingPickers: View {
    @Binding var doneness: Doneness?
    @Binding var juiciness: Juiciness?

    var body: some View {
        Picker("Tenderness", selection: $doneness) {
            Text("Not rated").tag(Doneness?.none)
            ForEach(Doneness.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Doneness?.some($0)) }
        }
        Picker("Juiciness", selection: $juiciness) {
            Text("Not rated").tag(Juiciness?.none)
            ForEach(Juiciness.allCases, id: \.self) { Text($0.rawValue.capitalized).tag(Juiciness?.some($0)) }
        }
    }
}
