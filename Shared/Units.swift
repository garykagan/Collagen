import Foundation

enum Units {
    /// Where the Fahrenheit/Celsius setting is stored, as true for Fahrenheit.
    static let fahrenheitKey = "useFahrenheit"
    /// The unit until the person picks one: what the iPhone's region uses.
    static let regionUsesFahrenheit = UnitTemperature(forLocale: .current) == .fahrenheit
    /// The setting, outside a view.
    static var usesFahrenheit: Bool {
        UserDefaults.standard.object(forKey: fahrenheitKey) as? Bool ?? regionUsesFahrenheit
    }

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

    /// A clock time, with its day when that isn't today: "6:12 PM",
    /// "11:30 PM yesterday", "2:15 AM tomorrow", "6:12 PM Sat" within a week,
    /// else "6:12 PM Dec 3".
    static func clock(_ date: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        let time = date.formatted(Date.FormatStyle(date: .omitted, time: .shortened, timeZone: calendar.timeZone))
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now),
                                           to: calendar.startOfDay(for: date)).day ?? 0
        switch days {
        case 0: return time
        case -1: return time + " yesterday"
        case 1: return time + " tomorrow"
        case -6...6:
            return time + " " + date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).weekday(.abbreviated))
        default:
            return time + " " + date.formatted(Date.FormatStyle(timeZone: calendar.timeZone).month(.abbreviated).day())
        }
    }

    static func duration(_ seconds: TimeInterval) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.hours, .minutes], width: .abbreviated))
    }
}
