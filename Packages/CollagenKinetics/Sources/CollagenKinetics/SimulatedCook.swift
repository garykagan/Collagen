import Foundation

/// A made-up cook with realistic temperatures, for the simulated probe and for tests.
///
/// 1-D heat conduction from the surface of a slab of meat to its centre, with
/// pit cycling, sensor noise and a surface held near wet-bulb until it dries.
/// T1 is the centre, T5 is just under the surface, T6–T8 read the cooker.
/// The same cook gives the same readings each time.
public struct SimulatedCook: Sendable {
    /// A stretch of the cook in one place: the steamer, the smoker, the counter.
    public struct Phase: Sendable {
        public var startHour: Double
        /// °C
        public var ambient: Double
        /// W/(m²·K)
        public var heatTransfer: Double
        /// 0 = no evaporative cooling
        public var hoursToDry: Double

        public init(startHour: Double, ambient: Double, heatTransfer: Double, hoursToDry: Double) {
            self.startHour = startHour
            self.ambient = ambient
            self.heatTransfer = heatTransfer
            self.hoursToDry = hoursToDry
        }
    }

    /// Between samples, in seconds.
    public let interval: TimeInterval
    public let samples: [ProbeSample]

    /// `thickness` in metres.
    public init(thickness: Double, phases: [Phase], hours: Double, interval: TimeInterval) {
        self.interval = interval
        let nodes = 15, diffusivity = 1.35e-7, conductivity = 0.48
        let dx = thickness / 2 / Double(nodes - 1)
        let dt = min(20, 0.4 * dx * dx / diffusivity)
        var rng = Noise(state: 42)
        var meat = Array(repeating: 5.0, count: nodes)
        var samples: [ProbeSample] = []
        var t = 0.0, nextSample = 0.0
        while t < hours * 3600 {
            let phase = phases.last { $0.startHour * 3600 <= t } ?? phases[0]
            let ambient = phase.ambient + 4 * sin(2 * .pi * t / 1500)
            var surface = min(ambient, 102)
            if phase.hoursToDry > 0 {
                let elapsed = t / 3600 - phase.startHour
                let dry = 1 / (1 + exp(-(elapsed - phase.hoursToDry) / (phase.hoursToDry * 0.2)))
                surface = 72 + (min(ambient, 100) - 72) * dry
            }
            if t >= nextSample {
                var temps = [0, 0.22, 0.45, 0.7, 0.93].map { depth -> Double in
                    let x = depth * Double(nodes - 1), i = Int(x)
                    return meat[i] + (meat[i + 1] - meat[i]) * (x - Double(i)) + .random(in: -0.25...0.25, using: &rng)
                }
                temps += (0..<3).map { _ in ambient + .random(in: -1.5...1.5, using: &rng) }
                samples.append(ProbeSample(time: t, temperatures: temps, inMeatSensors: [0, 1, 2, 3, 4]))
                nextSample += interval
            }
            let a = diffusivity * dt / (dx * dx), biot = phase.heatTransfer * dx / conductivity
            var next = meat
            next[0] += 2 * a * (meat[1] - meat[0])
            for i in 1..<(nodes - 1) { next[i] += a * (meat[i + 1] - 2 * meat[i] + meat[i - 1]) }
            next[nodes - 1] = (next[nodes - 2] + biot * surface) / (1 + biot)
            meat = next
            t += dt
        }
        self.samples = samples
    }

    /// The same cook, with the probe taken out for a while and put back in the
    /// same place. Its sensors follow the temperature around them with a delay.
    /// While it's out, only T1–T4 count as in the meat, as the real probe has it.
    public func removingProbe(atHour hour: Double, forMinutes minutes: Double, room: Double = 22) -> SimulatedCook {
        let out = hour * 3600, back = out + minutes * 60, delay = 40.0
        var temperatures = samples.first?.temperatures ?? [], previous = 0.0
        return SimulatedCook(interval: interval, samples: samples.map { s in
            let isOut = s.time >= out && s.time < back
            if s.time < out || s.time > back + 1800 {
                temperatures = s.temperatures
            } else {
                let left = exp(-(s.time - previous) / delay)
                temperatures = zip(temperatures, s.temperatures).map { now, meat in
                    let around = isOut ? room : meat
                    return around + (now - around) * left
                }
            }
            previous = s.time
            return ProbeSample(time: s.time, temperatures: temperatures, inMeatSensors: isOut ? [0, 1, 2, 3] : s.inMeatSensors)
        })
    }

    private init(interval: TimeInterval, samples: [ProbeSample]) {
        self.interval = interval
        self.samples = samples
    }

    /// Sample `index`, exactly `index` intervals into the cook. After the end,
    /// the temperatures stay at the last ones.
    public func sample(at index: Int) -> ProbeSample {
        let s = samples[min(max(index, 0), samples.count - 1)]
        return ProbeSample(time: Double(index) * interval, temperatures: s.temperatures, inMeatSensors: s.inMeatSensors)
    }

    private struct Noise: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
    }
}

extension SimulatedCook {
    /// What the app's simulated probe plays: a brisket steamed for 3 hours,
    /// smoked until it's past the brisket target, then rested on the counter.
    /// After 4.5 hours the probe comes out for 4 minutes to wrap the meat.
    /// One sample a minute.
    public static let steamThenSmoke = SimulatedCook(
        thickness: 0.065,
        phases: [
            Phase(startHour: 0, ambient: 100, heatTransfer: 150, hoursToDry: 0),
            Phase(startHour: 3, ambient: 121, heatTransfer: 20, hoursToDry: 1),
            Phase(startHour: 4.5, ambient: 121, heatTransfer: 20, hoursToDry: 0),
            Phase(startHour: 8, ambient: 22, heatTransfer: 10, hoursToDry: 0),
        ],
        hours: 12, interval: 60)
        .removingProbe(atHour: 4.5, forMinutes: 4)
}
