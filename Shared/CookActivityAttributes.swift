import ActivityKit
import Foundation

/// Shared by the app and the widget extension.
struct CookActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Converted fraction at the in-meat sensor with the least, 0…1.
        var conversion: Double
        var target: Double
        /// Forecast finish from the temperature trends; nil when too cold to estimate.
        var doneBy: Date?
        /// Core: the coldest in-meat sensor, °C.
        var coldestTemperature: Double
        var fahrenheit: Bool
        /// Optional so an activity started by an older version still decodes.
        var cutName: String?
        /// The probe's name now: it can change while the activity runs. Optional,
        /// as `cutName`.
        var probeName: String?
        /// Outermost in-meat sensor, °C. Optional, as `cutName`.
        var surfaceTemperature: Double?
        /// T8, the handle, °C. Optional, as `cutName`.
        var ambientTemperature: Double?
        /// Seconds after the probe left its charger when the target was reached.
        var reachedAfter: TimeInterval?
        /// The clock time the target was reached.
        var reachedAt: Date?
        /// A small copy of the cook screen's graph. Optional, as `cutName`.
        var graph: Sparkline?

        /// The same as the package's `TargetRule`, which the widget doesn't link:
        /// done as soon as the percent shown is the target.
        var reached: Bool { conversion >= ((target * 100).rounded() - 0.5) / 100 }
        var progress: Double { min(conversion / max(target, 0.0001), 1) }
    }

    /// The cook screen's graph, cut down to fit the 4 KB an activity's state may
    /// use: at most `maximumPoints` readings and `maximumForecastPoints` forecast
    /// points, stored as whole numbers.
    struct Sparkline: Codable, Hashable {
        /// Minutes since the probe left its charger.
        var minutes: [Int]
        /// Core temperature, tenths of °C.
        var core: [Int]
        /// Converted, 0…100.
        var percent: [Int]
        /// The core forecast up to the done time. Empty when there is none.
        var forecastMinutes: [Int]
        var forecastCore: [Int]

        static let maximumPoints = 40
        static let maximumForecastPoints = 12

        /// At most `count` items, evenly spaced, keeping the first and last.
        static func evenlySpaced<T>(_ items: [T], count: Int) -> [T] {
            guard items.count > count, count > 1 else { return items }
            return (0..<count).map { items[Int((Double($0) * Double(items.count - 1) / Double(count - 1)).rounded())] }
        }
    }

    var probeID: String
    /// The name when the activity started.
    var probeName: String

    /// A tap on the activity opens the app with this. iOS gives it straight to the
    /// app, so its scheme isn't registered and other apps can't open it.
    var url: URL? { URL(string: "\(Self.urlPrefix)\(probeID)") }

    /// The probe a tapped activity belongs to; nil for any other URL.
    static func probeID(from url: URL) -> String? {
        let text = url.absoluteString
        guard text.hasPrefix(urlPrefix), text.count > urlPrefix.count else { return nil }
        return String(text.dropFirst(urlPrefix.count))
    }

    private static let urlPrefix = "collagen://probe/"
}
