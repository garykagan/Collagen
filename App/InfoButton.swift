import SwiftUI

/// An "i" button that explains the row it's in. The row has to be Equatable if its
/// screen redraws often, so an open explanation isn't disturbed.
struct InfoButton<Info: View>: View {
    let accessibilityLabel: String
    @ViewBuilder let info: () -> Info
    @State private var isShown = false

    var body: some View {
        Button {
            isShown = true
        } label: {
            Image(systemName: "info.circle")
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(accessibilityLabel)
        .popover(isPresented: $isShown) {
            VStack(alignment: .leading, spacing: 10, content: info)
                .font(.subheadline)
                .fixedSize(horizontal: false, vertical: true)
                .padding()
                .frame(idealWidth: 320)
                .presentationCompactAdaptation(.popover)
        }
    }
}
