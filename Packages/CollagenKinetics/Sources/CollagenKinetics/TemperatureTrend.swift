import Foundation

/// Where one sensor's temperature is heading: an exponential approach to a ceiling.
///
///     T(t) = ceiling − (ceiling − T₀) · exp(−t / τ)
///
/// That is how the inside of a piece of meat warms once heat has reached it.
/// Only the starting slope is fitted. The ceiling comes from the cooker, because
/// fitting it too makes the result jump around whenever the curve is nearly straight.
struct TemperatureTrend: Equatable {
    var temperature: Double   // °C now, smoothed
    var ceiling: Double       // °C
    var ratePerSecond: Double // 1/τ; 0 holds the temperature

    /// Wet meat can't get much hotter than boiling water, however hot the cooker is.
    static let wetMeatLimit = 100.0
    static let window: TimeInterval = 20 * 60
    static let minimumSpan: TimeInterval = 5 * 60
    static let minimumSamples = 6
    /// Fastest believable approach (τ = 15 min), so noise can't promise a sudden finish.
    static let maximumRate = 1.0 / 900

    func temperature(after seconds: TimeInterval) -> Double {
        ceiling - (ceiling - temperature) * exp(-ratePerSecond * seconds)
    }

    static func held(at celsius: Double) -> TemperatureTrend {
        TemperatureTrend(temperature: celsius, ceiling: celsius, ratePerSecond: 0)
    }

    /// Fits a line through `samples` for one sensor. Holds the latest reading if
    /// there is too little data, and holds the smoothed one if the sensor is
    /// moving away from the ceiling (say, a wet surface cooling in a hot smoker).
    static func fit(_ samples: ArraySlice<ProbeSample>, sensor: Int, ceiling: Double?) -> TemperatureTrend {
        guard let last = samples.last, let first = samples.first else { return held(at: 0) }
        let latest = last.temperatures[sensor]
        guard let ceiling,
              samples.count >= minimumSamples,
              last.time - first.time >= minimumSpan else { return held(at: latest) }

        let n = Double(samples.count)
        let meanTime = samples.reduce(0) { $0 + $1.time } / n
        let mean = samples.reduce(0) { $0 + $1.temperatures[sensor] } / n
        var covariance = 0.0, variance = 0.0
        for s in samples {
            covariance += (s.time - meanTime) * (s.temperatures[sensor] - mean)
            variance += (s.time - meanTime) * (s.time - meanTime)
        }
        guard variance > 0, covariance.isFinite else { return held(at: latest) }
        let slope = covariance / variance
        let now = mean + slope * (last.time - meanTime)

        let headroom = ceiling - now
        guard abs(headroom) > 1 else { return held(at: now) }
        let rate = min(max(slope / headroom, 0), maximumRate)
        return rate > 0 ? TemperatureTrend(temperature: now, ceiling: ceiling, ratePerSecond: rate) : held(at: now)
    }

    /// The handle sensor's median, limited to boiling. The median rides out pit
    /// cycling and an opened lid. nil if the handle has no usable reading.
    static func ceiling(_ samples: ArraySlice<ProbeSample>) -> Double? {
        let ambient = samples.compactMap { $0.temperatures.last }.filter(\.isFinite).sorted()
        guard !ambient.isEmpty else { return nil }
        return min(ambient[ambient.count / 2], wetMeatLimit)
    }
}

extension KineticParameters {
    /// Time until `equivalentSeconds` more have accumulated along `trend`, or nil
    /// if that takes more than a week.
    func time(toAccumulate equivalentSeconds: Double, along trend: TemperatureTrend) -> TimeInterval? {
        var remaining = equivalentSeconds
        var t: TimeInterval = 0
        var rate = relativeRate(atCelsius: trend.temperature)
        if trend.ratePerSecond > 0 {
            while t < 24 * 3600 {
                let dt: TimeInterval = t < 2 * 3600 ? 60 : 300
                let next = relativeRate(atCelsius: trend.temperature(after: t + dt))
                let step = 0.5 * (rate + next) * dt
                if step >= remaining { return t + dt * remaining / step }
                remaining -= step
                rate = next
                t += dt
            }
        }
        // Holding steady, or a day out and as good as settled.
        guard rate > 1e-6 else { return nil }
        let total = t + remaining / rate
        return total > 7 * 24 * 3600 ? nil : total
    }
}
