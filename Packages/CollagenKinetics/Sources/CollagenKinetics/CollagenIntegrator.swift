import Foundation

/// One reading from the probe.
public struct ProbeSample: Codable, Equatable, Sendable {
    /// Seconds since the start of the probe session.
    public var time: TimeInterval
    /// Sensor temperatures in °C, T1 (tip) … T8 (handle).
    public var temperatures: [Double]
    /// 0-based indices of the sensors that are inside the meat.
    public var inMeatSensors: [Int]

    public init(time: TimeInterval, temperatures: [Double], inMeatSensors: [Int]) {
        self.time = time
        self.temperatures = temperatures
        self.inMeatSensors = inMeatSensors
    }

    /// The coldest sensor in the meat, °C. nil if none is.
    public var coreTemperature: Double? {
        inMeatSensors.filter(temperatures.indices.contains).map { temperatures[$0] }.filter(\.isFinite).min()
    }
}

/// Snapshot of where the cook stands.
public struct CollagenSummary: Equatable, Sendable {
    /// Sensor (0-based) with the least conversion; it decides "done".
    public var limitingSensor: Int
    /// Converted fraction at the limiting sensor, 0…1.
    public var conversion: Double
    /// Equivalent time (the app's "Equal to" row) at the limiting sensor, as hours at the reference temperature.
    /// Depends only on Ea, so it survives changes to the reference rate.
    public var equivalentHoursAtReference: Double
    public var limitingTemperature: Double
    public var target: Double
    public var reachedTarget: Bool { TargetRule.isReached(conversion, target: target) }
    /// Forecast time until every in-meat sensor reaches the target, with each one
    /// following its recent trend (see `TemperatureTrend`). It can't foresee a
    /// change of cooker, wrapping, or the end of a stall. nil during the first
    /// `CollagenIntegrator.forecastWarmUp` of readings, while the probe is out of
    /// the meat, or if the meat is too cold for the estimate to mean anything.
    public var secondsToTarget: TimeInterval?
    /// The probe is out of the meat, or not back to its temperature yet. Until
    /// then the conversion stays where it was.
    public var probeIsOut = false
    /// Time until there are enough readings for a forecast. 0 once there are.
    public var forecastWait: TimeInterval = 0
}

/// One point of a forecast.
public struct TemperatureForecastPoint: Equatable, Sendable {
    /// Seconds since the start of the probe session.
    public var time: TimeInterval
    /// The coldest in-meat temperature.
    public var celsius: Double
    /// Converted at the in-meat sensor with the least, 0…1.
    public var conversion: Double

    public init(time: TimeInterval, celsius: Double, conversion: Double) {
        self.time = time
        self.celsius = celsius
        self.conversion = conversion
    }
}

/// Integrates first-order Arrhenius kinetics separately at each probe sensor.
///
/// Per step the rate is averaged between the two samples (trapezoid rule, in
/// steps of at most a minute along a straight line between them) and the result is accumulated as equivalent seconds at the reference temperature.
/// Conversion is then 1 − exp(−k_ref · equivalent seconds), which is exact for
/// first-order kinetics given that average rate.
///
/// Readings from while the probe was out of the meat don't count. The time does:
/// the meat stayed hot, so it's bridged like a gap once the probe is back.
public struct CollagenIntegrator: Sendable {
    public let parameters: KineticParameters
    public private(set) var equivalentSeconds: [Double]
    public private(set) var lastSample: ProbeSample?
    /// Total time inside gaps longer than `maximumGap`, bridged by straight-line interpolation.
    public private(set) var bridgedGapSeconds: TimeInterval = 0
    public var maximumGap: TimeInterval = 15 * 60
    /// Samples further apart than this are integrated in several steps.
    private static let longestStep: TimeInterval = 60
    /// Samples for fitting the trend. May hold some older than the window.
    private var recent: [ProbeSample] = []
    private var removal = ProbeRemoval()
    /// `equivalentSeconds` at the last few samples, because it takes some of them
    /// to notice that the probe is out.
    private var history: [(time: TimeInterval, equivalentSeconds: [Double])] = []
    private var equivalentSecondsWhenRemoved: [Double] = []
    /// °C. Further off than this after the probe was out, it's in another place.
    private static let samePlace = 1.5

    public init(parameters: KineticParameters, sensorCount: Int = 8) {
        self.parameters = parameters
        self.equivalentSeconds = Array(repeating: 0, count: sensorCount)
    }

    /// Samples must arrive in time order. Out-of-order samples are ignored, so
    /// rebuild the integrator if older data shows up later.
    public mutating func add(_ sample: ProbeSample) {
        guard let previous = lastSample else {
            lastSample = sample
            recent = [sample]
            _ = removal.update(sample)
            remember(sample.time)
            return
        }
        let dt = sample.time - previous.time
        guard dt > 0 else { return }

        lastSample = sample
        switch removal.update(sample) {
        case .removed(let before):
            recent.removeAll { $0.time > before.time }
            equivalentSecondsWhenRemoved = history.last { $0.time <= before.time }?.equivalentSeconds ?? equivalentSeconds
            return
        case .returned(let before):
            // What was counted before the drop was noticed is part of this.
            let counted = equivalentSeconds
            equivalentSeconds = equivalentSecondsWhenRemoved
            accumulate(from: before, to: sample)
            equivalentSeconds = zip(equivalentSeconds, counted).map(max)
            // In another place it's another temperature, and not a trend.
            let moved = inMeat(sample).contains {
                abs(sample.temperatures[$0] - before.temperatures[$0]) > Self.samePlace
            }
            recent = moved ? [sample] : recent + [sample]
            remember(sample.time)
            return
        case .gaveUp:
            recent = [sample]
            remember(sample.time)
            return
        case nil:
            if removal.lastInMeat != nil { return }
        }

        if dt > maximumGap { bridgedGapSeconds += dt }
        accumulate(from: previous, to: sample)
        remember(sample.time)
        recent.append(sample)
        // Trim in batches so adding a sample stays cheap.
        if recent.count > 64, recent[recent.count / 2].time < sample.time - TemperatureTrend.window {
            recent.removeFirst(recent.count / 2)
        }
    }

    private mutating func remember(_ time: TimeInterval) {
        history.removeAll { $0.time < time - ProbeRemoval.longestSpan }
        history.append((time, equivalentSeconds))
    }

    private mutating func accumulate(from previous: ProbeSample, to sample: ProbeSample) {
        let dt = sample.time - previous.time
        let count = min(equivalentSeconds.count, sample.temperatures.count, previous.temperatures.count)
        // Across a gap the temperature is taken to change in a straight line. The
        // rate doesn't: it grows exponentially, so averaging only the two ends
        // would count a long warm-up several times over.
        let steps = min(max(Int((dt / Self.longestStep).rounded(.up)), 1), 10_000)
        for i in 0..<count {
            let t0 = previous.temperatures[i], t1 = sample.temperatures[i]
            var rate = parameters.relativeRate(atCelsius: t0)
            var sum = 0.0
            for n in 1...steps {
                let next = parameters.relativeRate(atCelsius: t0 + (t1 - t0) * Double(n) / Double(steps))
                sum += 0.5 * (rate + next)
                rate = next
            }
            equivalentSeconds[i] += sum * dt / Double(steps)
        }
    }

    public mutating func add<S: Sequence>(contentsOf samples: S) where S.Element == ProbeSample {
        for s in samples { add(s) }
    }

    public func conversion(sensor: Int) -> Double {
        parameters.conversion(equivalentSeconds: equivalentSeconds[sensor])
    }

    /// The latest sample, or the last one before the probe was taken out. Outside
    /// the meat, the probe can't tell which of its sensors belong in it.
    private var lastSampleInMeat: ProbeSample? { removal.lastInMeat ?? lastSample }

    /// Conversion at the in-meat sensor with the least, as in `summary`, but
    /// without the forecast, so it's cheap to call for every sample.
    public var limitingConversion: Double? {
        guard let last = lastSampleInMeat else { return nil }
        return inMeat(last).map { conversion(sensor: $0) }.min()
    }

    /// The coldest in-meat temperature and the least conversion from the last
    /// sample to `duration` later, with each sensor following the trend that
    /// `summary`'s forecast uses. One point per `step`. Empty if no sensor is in
    /// the meat, or the probe is out.
    public func coreForecast(for duration: TimeInterval, step: TimeInterval) -> [TemperatureForecastPoint] {
        guard removal.lastInMeat == nil, let last = lastSample, duration > 0, step > 0 else { return [] }
        let sensors = inMeat(last)
        guard !sensors.isEmpty else { return [] }
        let (window, ceiling) = trendWindow(last: last)
        let trends = sensors.map { TemperatureTrend.fit(window, sensor: $0, ceiling: ceiling) }
        var equivalent = sensors.map { equivalentSeconds[$0] }
        var rates = trends.map { parameters.relativeRate(atCelsius: $0.temperature(after: 0)) }
        var points: [TemperatureForecastPoint] = []
        var t: TimeInterval = 0
        while true {
            let coldest = trends.map { $0.temperature(after: t) }.min()!
            let least = parameters.conversion(equivalentSeconds: equivalent.min()!)
            points.append(TemperatureForecastPoint(time: last.time + t, celsius: coldest, conversion: least))
            if t >= duration { break }
            // Integrate to the next point in steps of at most a minute, as
            // `time(toAccumulate:along:)` does, so the forecast reaches the
            // target at the same time as `secondsToTarget`.
            let next = min(t + step, duration)
            while t < next {
                let dt = min(60, next - t)
                for k in trends.indices {
                    let rate = parameters.relativeRate(atCelsius: trends[k].temperature(after: t + dt))
                    equivalent[k] += 0.5 * (rates[k] + rate) * dt
                    rates[k] = rate
                }
                t += dt
            }
        }
        return points
    }

    private func inMeat(_ sample: ProbeSample) -> [Int] {
        sample.inMeatSensors.filter { $0 >= 0 && $0 < equivalentSeconds.count && $0 < sample.temperatures.count }
    }

    /// The samples the trends are fitted to, and the cooker ceiling they head for.
    private func trendWindow(last: ProbeSample) -> (ArraySlice<ProbeSample>, Double?) {
        let start = recent.firstIndex { $0.time >= last.time - TemperatureTrend.window } ?? recent.endIndex
        let window = recent[start...].filter { $0.temperatures.count == last.temperatures.count }[...]
        return (window, TemperatureTrend.ceiling(window))
    }

    public var probeIsOut: Bool { removal.lastInMeat != nil }

    public func summary(target: Double) -> CollagenSummary? {
        guard let last = lastSample, let counted = lastSampleInMeat else { return nil }
        let sensors = inMeat(counted)
        guard let limiting = sensors.min(by: { equivalentSeconds[$0] < equivalentSeconds[$1] }) else { return nil }

        let x = conversion(sensor: limiting)
        return CollagenSummary(
            limitingSensor: limiting,
            conversion: x,
            equivalentHoursAtReference: equivalentSeconds[limiting] / 3600,
            limitingTemperature: last.temperatures[limiting],
            target: target,
            secondsToTarget: probeIsOut ? nil : forecast(sensors: sensors, last: last, target: target),
            probeIsOut: probeIsOut,
            forecastWait: max(0, Self.forecastWarmUp - (last.time - (recent.first?.time ?? last.time)))
        )
    }

    /// How much of a cook the forecast needs before it gives an estimate. With
    /// less, there is no trend, and holding the current temperatures gives
    /// estimates of days for meat that just went in.
    public static let forecastWarmUp: TimeInterval = TemperatureTrend.minimumSpan

    private func forecast(sensors: [Int], last: ProbeSample, target: Double) -> TimeInterval? {
        let neededEquivalent = parameters.equivalentSeconds(forConversion: TargetRule.doneConversion(for: target))
        let (window, ceiling) = trendWindow(last: last)
        guard let first = window.first, last.time - first.time >= Self.forecastWarmUp,
              window.count >= TemperatureTrend.minimumSamples else { return nil }

        var worst: TimeInterval = 0
        for i in sensors {
            let remaining = neededEquivalent - equivalentSeconds[i]
            if remaining <= 0 { continue }
            let trend = TemperatureTrend.fit(window, sensor: i, ceiling: ceiling)
            guard let time = parameters.time(toAccumulate: remaining, along: trend) else { return nil }
            worst = max(worst, time)
        }
        return worst
    }
}
