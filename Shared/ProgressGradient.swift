import SwiftUI

/// The shading under the core line: one gradient along the time axis, so the
/// color changes smoothly with the progress instead of in steps.
enum ProgressGradient {
    /// A new color stop each time the progress grows by this much. Smaller steps
    /// make no visible difference, and a cook can have hundreds of points.
    private static let step = 1.0 / 60

    /// `points` are in time order, with `progress` from 0 to 1 (the target). The
    /// gradient runs from the first point to the last, so the area it fills must too.
    static func make(_ points: [(hours: Double, progress: Double)], color: (Double) -> Color) -> LinearGradient {
        guard let first = points.first, let last = points.last, last.hours > first.hours else {
            return LinearGradient(colors: [color(points.last?.progress ?? 0)], startPoint: .leading, endPoint: .trailing)
        }
        var kept = [first]
        for p in points where p.progress - kept[kept.count - 1].progress >= step { kept.append(p) }
        kept.append(last)
        let stops = kept.map {
            Gradient.Stop(color: color($0.progress), location: ($0.hours - first.hours) / (last.hours - first.hours))
        }
        return LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing)
    }
}
