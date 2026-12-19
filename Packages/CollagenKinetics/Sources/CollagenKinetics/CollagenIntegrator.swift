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
}

/// Snapshot of where the cook stands.
public struct CollagenSummary: Equatable, Sendable {
    /// Sensor (0-based) with the least conversion; it decides "done".
    public var limitingSensor: Int
    /// Converted fraction at the limiting sensor, 0…1.
    public var conversion: Double
    /// Collagen "dose" at the limiting sensor, as hours at the reference temperature.
    /// Depends only on Ea, so it survives changes to the reference rate.
    public var equivalentHoursAtReference: Double
    public var limitingTemperature: Double
    public var target: Double
    public var reachedTarget: Bool { conversion >= target }
    /// Forecast time until every in-meat sensor reaches the target, with each one
    /// following its recent trend (see `TemperatureTrend`). It can't foresee a
    /// change of cooker, wrapping, or the end of a stall. nil if the meat is too
    /// cold for the estimate to mean anything.
    public var secondsToTarget: TimeInterval?
}

/// Integrates first-order Arrhenius kinetics separately at each probe sensor.
///
/// Per step the rate is averaged between the two samples (trapezoid rule) and
/// the result is accumulated as equivalent seconds at the reference temperature.
/// Conversion is then 1 − exp(−k_ref · equivalent seconds), which is exact for
/// first-order kinetics given that average rate.
public struct CollagenIntegrator: Sendable {
    public let parameters: KineticParameters
    public private(set) var equivalentSeconds: [Double]
    public private(set) var lastSample: ProbeSample?
    /// Total time inside gaps longer than `maximumGap`, bridged by straight-line interpolation.
    public private(set) var bridgedGapSeconds: TimeInterval = 0
    public var maximumGap: TimeInterval = 15 * 60
    /// Samples for fitting the trend. May hold some older than the window.
    private var recent: [ProbeSample] = []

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
            return
        }
        let dt = sample.time - previous.time
        guard dt > 0 else { return }
        if dt > maximumGap { bridgedGapSeconds += dt }

        let count = min(equivalentSeconds.count, sample.temperatures.count, previous.temperatures.count)
        for i in 0..<count {
            let r0 = parameters.relativeRate(atCelsius: previous.temperatures[i])
            let r1 = parameters.relativeRate(atCelsius: sample.temperatures[i])
            equivalentSeconds[i] += 0.5 * (r0 + r1) * dt
        }
        lastSample = sample
        recent.append(sample)
        // Trim in batches so adding a sample stays cheap.
        if recent.count > 64, recent[recent.count / 2].time < sample.time - TemperatureTrend.window {
            recent.removeFirst(recent.count / 2)
        }
    }

    public mutating func add<S: Sequence>(contentsOf samples: S) where S.Element == ProbeSample {
        for s in samples { add(s) }
    }

    public func conversion(sensor: Int) -> Double {
        parameters.conversion(equivalentSeconds: equivalentSeconds[sensor])
    }

    public func summary(target: Double) -> CollagenSummary? {
        guard let last = lastSample else { return nil }
        let sensors = last.inMeatSensors.filter { $0 >= 0 && $0 < equivalentSeconds.count && $0 < last.temperatures.count }
        guard let limiting = sensors.min(by: { equivalentSeconds[$0] < equivalentSeconds[$1] }) else { return nil }

        let x = conversion(sensor: limiting)
        return CollagenSummary(
            limitingSensor: limiting,
            conversion: x,
            equivalentHoursAtReference: equivalentSeconds[limiting] / 3600,
            limitingTemperature: last.temperatures[limiting],
            target: target,
            secondsToTarget: forecast(sensors: sensors, last: last, target: target)
        )
    }

    private func forecast(sensors: [Int], last: ProbeSample, target: Double) -> TimeInterval? {
        let neededEquivalent = parameters.equivalentSeconds(forConversion: target)
        let start = recent.firstIndex { $0.time >= last.time - TemperatureTrend.window } ?? recent.endIndex
        let window = recent[start...].filter { $0.temperatures.count == last.temperatures.count }[...]
        let ceiling = TemperatureTrend.ceiling(window)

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
