import Foundation

/// One point of the temperature graph: a sample and how much collagen had
/// converted by then.
public struct GraphPoint: Equatable, Sendable {
    public let sample: ProbeSample
    /// Converted at the in-meat sensor with the least, 0…1, as in the headline.
    public let conversion: Double
    public var time: TimeInterval { sample.time }
    public var hours: Double { sample.time / 3600 }

    public init(sample: ProbeSample, conversion: Double) {
        self.sample = sample
        self.conversion = conversion
    }

    /// Points for a saved cook, from its samples.
    public static func points(from samples: [ProbeSample], parameters: KineticParameters) -> [GraphPoint] {
        var integrator = CollagenIntegrator(parameters: parameters)
        return samples.map { s in
            integrator.add(s)
            return GraphPoint(sample: s, conversion: integrator.limitingConversion ?? 0)
        }
    }

    /// More points than this don't show on a phone; they only slow the chart.
    private static let maximumPoints = 500

    /// Evenly thinned to about `maximumPoints`, keeping the last one.
    public static func thinned(_ points: [GraphPoint]) -> [GraphPoint] {
        guard points.count > maximumPoints, let last = points.last else { return points }
        let step = (points.count + maximumPoints - 1) / maximumPoints
        var out = stride(from: 0, to: points.count, by: step).map { points[$0] }
        if out.last != last { out.append(last) }
        return out
    }
}
