import ActivityKit
import Foundation

/// Shared by the app and the widget extension.
struct CookActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        /// Converted fraction at the coldest in-meat sensor, 0…1.
        var conversion: Double
        var target: Double
        /// Forecast finish from the temperature trends; nil when too cold to estimate.
        var doneBy: Date?
        /// Coldest in-meat sensor, °C.
        var coldestTemperature: Double
        var fahrenheit: Bool
        /// Optional so an activity started by an older version still decodes.
        var cutName: String?

        var reached: Bool { conversion >= target }
        var progress: Double { min(conversion / max(target, 0.0001), 1) }
    }

    var probeID: String
    var probeName: String
}
