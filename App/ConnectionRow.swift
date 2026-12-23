import SwiftUI

/// "Connection: Connected", with an info button that says through what.
struct ConnectionRow: View, Equatable {
    let label: String
    /// nil when not connected.
    let route: ProbeRoute?

    var body: some View {
        LabeledContent {
            Text(label)
        } label: {
            HStack(spacing: 6) {
                Text("Connection")
                if let route {
                    InfoButton(accessibilityLabel: "About this connection") {
                        Text(route.title).font(.headline)
                        Text(route.explanation)
                        Text(route.advice).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }
}
