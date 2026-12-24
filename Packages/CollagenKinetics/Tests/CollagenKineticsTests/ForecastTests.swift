import XCTest
@testable import CollagenKinetics

/// Checks the time-to-target forecast against simulated cooks whose real finish is known.
final class ForecastTests: XCTestCase {
    let p = KineticParameters.default

    typealias Phase = SimulatedCook.Phase

    func cook(thickness: Double, phases: [Phase], hours: Double) -> [ProbeSample] {
        SimulatedCook(thickness: thickness, phases: phases, hours: hours, interval: 30).samples
    }

    /// Median |error| in minutes over the part of the cook with `range` hours left,
    /// for the forecast and for holding the current temperatures.
    func errors(_ samples: [ProbeSample], hoursLeft range: ClosedRange<Double>) -> (forecast: Double, held: Double)? {
        let target = 0.5, needed = p.equivalentSeconds(forConversion: TargetRule.doneConversion(for: target))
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
                // Thin meat that dries late is the hard one, at about 21. The rest are under 7.
                XCTAssertLessThan(e.forecast, 22, "\(name), \(thickness) m")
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
