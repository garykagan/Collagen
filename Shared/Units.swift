import Foundation

enum Units {
    static func temperature(_ celsius: Double?, fahrenheit: Bool) -> String {
        guard let c = celsius else { return "—" }
        return fahrenheit ? String(format: "%.0f °F", c * 9 / 5 + 32) : String(format: "%.1f °C", c)
    }

    static func percent(_ fraction: Double) -> String {
        String(format: "%.0f %%", fraction * 100)
    }

    /// A forecast, rounded so it doesn't look more exact than it is.
    static func estimate(_ seconds: TimeInterval) -> String {
        let step: TimeInterval = seconds < 3600 ? 60 : seconds < 6 * 3600 ? 300 : 1800
        return duration(max((seconds / step).rounded() * step, 60))
    }

    /// Keeps each number on the same line as its unit.
    static func keepTogether(_ text: String) -> String {
        text.replacingOccurrences(of: " °", with: "\u{00A0}°")
            .replacingOccurrences(of: " %", with: "\u{00A0}%")
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
