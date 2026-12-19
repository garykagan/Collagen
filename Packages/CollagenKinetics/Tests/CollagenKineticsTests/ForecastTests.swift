import XCTest
@testable import CollagenKinetics

/// Checks the time-to-target forecast against simulated cooks whose real finish is known.
final class ForecastTests: XCTestCase {
    let p = KineticParameters.default

    struct Phase {
        var startHour: Double
        var ambient: Double        // °C
        var heatTransfer: Double   // W/(m²·K)
        var hoursToDry: Double     // 0 = no evaporative cooling
    }

    struct Noise: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return state ^ (state >> 31)
        }
    }

    /// 1-D heat conduction from the surface of a slab to its centre, with pit
    /// cycling, sensor noise and a surface held near wet-bulb until it dries.
    /// T1 is the centre, T5 is just under the surface, T6–T8 read the cooker.
    func cook(thickness: Double, phases: [Phase], hours: Double) -> [ProbeSample] {
        let nodes = 15, diffusivity = 1.35e-7, conductivity = 0.48
        let dx = thickness / 2 / Double(nodes - 1)
        let dt = min(20, 0.4 * dx * dx / diffusivity)
        var rng = Noise(state: 42)
        var meat = Array(repeating: 5.0, count: nodes)
        var samples: [ProbeSample] = []
        var t = 0.0, nextSample = 0.0
        while t < hours * 3600 {
            let phase = phases.last { $0.startHour * 3600 <= t }!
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
                nextSample += 30
            }
            let a = diffusivity * dt / (dx * dx), biot = phase.heatTransfer * dx / conductivity
            var next = meat
            next[0] += 2 * a * (meat[1] - meat[0])
            for i in 1..<(nodes - 1) { next[i] += a * (meat[i + 1] - 2 * meat[i] + meat[i - 1]) }
            next[nodes - 1] = (next[nodes - 2] + biot * surface) / (1 + biot)
            meat = next
            t += dt
        }
        return samples
    }

    /// Median |error| in minutes over the part of the cook with `range` hours left,
    /// for the forecast and for holding the current temperatures.
    func errors(_ samples: [ProbeSample], hoursLeft range: ClosedRange<Double>) -> (forecast: Double, held: Double)? {
        let target = 0.5, needed = p.equivalentSeconds(forConversion: target)
        var integ = CollagenIntegrator(parameters: p)
        var guesses: [(time: Double, forecast: Double, held: Double)] = []
        for (n, s) in samples.enumerated() {
            integ.add(s)
            guard let summary = integ.summary(target: target) else { return nil }
            if summary.reachedTarget {
                let used = guesses.filter { range.contains((s.time - $0.time) / 3600) }
                func median(_ guess: (Double, Double) -> Double, _ key: KeyPath<(time: Double, forecast: Double, held: Double), Double>) -> Double {
                    let e = used.map { guess($0[keyPath: key], s.time - $0.time) }.sorted()
                    return e.isEmpty ? .nan : e[e.count / 2] / 60
                }
                return (median({ abs($0 - $1) }, \.forecast), median({ abs($0 - $1) }, \.held))
            }
            if n % 10 == 0 {
                let held = s.inMeatSensors.map {
                    (needed - integ.equivalentSeconds[$0]) / p.relativeRate(atCelsius: s.temperatures[$0])
                }.max()!
                guesses.append((s.time, summary.secondsToTarget ?? .infinity, held))
            }
        }
        return nil
    }

    func testForecastBeatsHoldingTemperatureOnSimulatedCooks() throws {
        let steam = Phase(startHour: 0, ambient: 100, heatTransfer: 150, hoursToDry: 0)
        let scenarios: [(String, [Phase])] = [
            ("steam", [steam]),
            ("wrapped in the oven", [Phase(startHour: 0, ambient: 135, heatTransfer: 25, hoursToDry: 0)]),
            ("smoke with a stall", [Phase(startHour: 0, ambient: 121, heatTransfer: 20, hoursToDry: 5)]),
            ("steam, then smoke", [steam, Phase(startHour: 3, ambient: 121, heatTransfer: 20, hoursToDry: 0)]),
            ("steam, then smoke wet", [steam, Phase(startHour: 2, ambient: 121, heatTransfer: 20, hoursToDry: 2)]),
        ]
        for (name, phases) in scenarios {
            for thickness in [0.05, 0.065, 0.08] {
                let e = try XCTUnwrap(errors(cook(thickness: thickness, phases: phases, hours: 14), hoursLeft: 1...3))
                print("\(name), \(Int(thickness * 1000)) mm: off by \(Int(e.forecast.rounded())) min; holding: \(Int(e.held.rounded())) min")
                XCTAssertLessThan(e.forecast, e.held, "\(name), \(thickness) m")
                XCTAssertLessThan(e.forecast, 20, "\(name), \(thickness) m")
            }
        }
    }

    /// Ten minutes of samples moving at `slope` °C/h in a cooker at `ambient`.
    func trend(from start: Double, slope: Double, ambient: Double, minutes: Double = 10) -> TemperatureTrend {
        let s = stride(from: 0.0, through: minutes * 60, by: 30).map { t in
            ProbeSample(time: t, temperatures: Array(repeating: start + slope * t / 3600, count: 7) + [ambient], inMeatSensors: [0])
        }
        return .fit(s[...], sensor: 0, ceiling: TemperatureTrend.ceiling(s[...]))
    }

    func testTrendLevelsOffAtCookerOrBoiling() {
        XCTAssertEqual(trend(from: 60, slope: 12, ambient: 80).temperature(after: 1e6), 80, accuracy: 0.01)
        XCTAssertEqual(trend(from: 60, slope: 12, ambient: 130).temperature(after: 1e6), 100, accuracy: 0.01)
    }

    func testTrendStartsAtTheMeasuredSlope() {
        let t = trend(from: 60, slope: 12, ambient: 130)
        XCTAssertEqual(t.temperature, 62, accuracy: 1e-6)
        XCTAssertEqual((t.temperature(after: 60) - t.temperature) * 60, 12, accuracy: 0.1)
    }

    func testTrendHoldsWithoutEnoughDataOrWhenMovingAway() {
        XCTAssertEqual(trend(from: 60, slope: 12, ambient: 130, minutes: 2).ratePerSecond, 0)
        XCTAssertEqual(trend(from: 90, slope: -10, ambient: 130).ratePerSecond, 0)
    }

    func testRestingMeatCoolsTowardTheRoom() {
        let t = trend(from: 90, slope: -10, ambient: 22)
        XCTAssertLessThan(t.temperature(after: 3600), 82)
        XCTAssertEqual(t.temperature(after: 1e6), 22, accuracy: 0.01)
    }
}
