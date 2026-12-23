import SwiftUI

/// The Bluetooth symbol with a line through it, for when readings can't arrive.
/// Drawn here because SF Symbols has no Bluetooth symbol. Takes the foreground
/// color, and grows with the text size.
struct BluetoothSlashIcon: View {
    @ScaledMetric private var height: CGFloat

    init(height: CGFloat = 18, relativeTo style: Font.TextStyle = .footnote) {
        _height = ScaledMetric(wrappedValue: height, relativeTo: style)
    }

    var body: some View {
        Symbol()
            .stroke(style: StrokeStyle(lineWidth: height * 0.085, lineCap: .round, lineJoin: .round))
            .frame(width: height, height: height)
            .accessibilityHidden(true)
    }

    private struct Symbol: Shape {
        func path(in rect: CGRect) -> Path {
            func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
                CGPoint(x: rect.minX + x * rect.width, y: rect.minY + y * rect.height)
            }
            return Path {
                $0.addLines([point(0.27, 0.28), point(0.73, 0.72), point(0.5, 0.95),
                             point(0.5, 0.05), point(0.73, 0.28), point(0.27, 0.72)])
                // The slash follows the symbol's own diagonal, so it hides none of it at small sizes.
                $0.move(to: point(0.06, 0.079))
                $0.addLine(to: point(0.94, 0.921))
            }
        }
    }
}
