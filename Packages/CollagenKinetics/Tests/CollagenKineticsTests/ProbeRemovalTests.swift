import XCTest
@testable import CollagenKinetics

/// Takes the probe out of simulated cooks and compares them with the same cook left alone.
final class ProbeRemovalTests: XCTestCase {
    static func cook(interval: TimeInterval) -> SimulatedCook {
        SimulatedCook(thickness: 0.065, phases: [
            .init(startHour: 0, ambient: 100, heatTransfer: 150, hoursToDry: 0),
            .init(startHour: 3, ambient: 121, heatTransfer: 20, hoursToDry: 1),
        ], hours: 7, interval: interval)
    }
    static let untouched = cook(interval: 30)

    struct Step { var sample: ProbeSample, summary: CollagenSummary, alert: CookAlert? }

    func run(_ samples: [ProbeSample]) -> [Step] {
        var integrator = CollagenIntegrator(parameters: .default), alerts = CookAlerts()
        return samples.map { s in
            integrator.add(s)
            let summary = integrator.summary(target: 0.5)!
            return Step(sample: s, summary: summary, alert: alerts.check(summary))
        }
    }

    func testWrappingDoesNotUpsetTheCook() throws {
        let plain = run(Self.untouched.samples)
        for (hour, minutes) in [(4.8, 3.0), (4.8, 8.0), (5.2, 3.0), (6.0, 3.0)] {
            let steps = run(Self.untouched.removingProbe(atHour: hour, forMinutes: minutes).samples)
            let out = steps.filter(\.summary.probeIsOut)
            let first = try XCTUnwrap(out.first), last = try XCTUnwrap(out.last)
            XCTAssertEqual(first.sample.time, hour * 3600, accuracy: 90)
            XCTAssertLessThan(last.sample.time, (hour * 60 + minutes + 6) * 60, "stays paused too long")
            XCTAssertTrue(out.allSatisfy { $0.summary.secondsToTarget == nil && $0.summary.conversion == first.summary.conversion })
            for (a, b) in zip(steps, steps.dropFirst()) { XCTAssertGreaterThanOrEqual(b.summary.conversion, a.summary.conversion) }

            for (a, b) in zip(plain, steps) where b.sample.time > last.sample.time {
                XCTAssertEqual(a.summary.conversion, b.summary.conversion, accuracy: 0.002)
                XCTAssertEqual(a.summary.secondsToTarget!, b.summary.secondsToTarget!, accuracy: 5 * 60)
            }
            let expected = plain.filter { $0.alert != nil }, alerted = steps.filter { $0.alert != nil }
            XCTAssertEqual(alerted.count, 2)
            for (a, b) in zip(expected, alerted) {
                // One that is due while the probe is out goes out once it's back.
                let isOut = (first.sample.time...last.sample.time).contains(a.sample.time)
                XCTAssertEqual(isOut ? last.sample.time : a.sample.time, b.sample.time, accuracy: 5 * 60)
            }
        }
    }

    /// Saved cooks have one sample a minute, and should show the same.
    func testWorksWithOneSampleAMinute() {
        let plain = run(Self.cook(interval: 60).samples)
        let steps = run(Self.cook(interval: 60).removingProbe(atHour: 4.8, forMinutes: 4).samples)
        XCTAssertTrue(steps.contains { $0.summary.probeIsOut })
        XCTAssertFalse(steps.last!.summary.probeIsOut)
        XCTAssertEqual(steps.last!.summary.conversion, plain.last!.summary.conversion, accuracy: 0.002)
    }

    func testMovingTheMeatIsNotARemoval() {
        var phases: [SimulatedCook.Phase] = [
            .init(startHour: 0, ambient: 100, heatTransfer: 150, hoursToDry: 0),
            .init(startHour: 3, ambient: 121, heatTransfer: 20, hoursToDry: 2),
            .init(startHour: 6, ambient: 22, heatTransfer: 25, hoursToDry: 0),
        ]
        for thickness in [0.04, 0.065, 0.08] {
            // Onto the counter, then into ice water.
            for last in [(22.0, 25.0), (0.0, 500.0)] {
                phases[2].ambient = last.0
                phases[2].heatTransfer = last.1
                let samples = SimulatedCook(thickness: thickness, phases: phases, hours: 8, interval: 30).samples
                XCTAssertFalse(run(samples).contains { $0.summary.probeIsOut }, "\(thickness) m, \(last.0) °C")
            }
        }
    }

    func readings(from start: TimeInterval, minutes: Double, meat: Double, handle: Double) -> [ProbeSample] {
        stride(from: start, to: start + minutes * 60, by: 5).map {
            ProbeSample(time: $0, temperatures: Array(repeating: meat, count: 5) + Array(repeating: handle, count: 3),
                        inMeatSensors: [0, 1, 2, 3, 4])
        }
    }

    func testProbeLeftOutStopsCountingAndGivesUpAfterHalfAnHour() {
        let steps = run(readings(from: 0, minutes: 60, meat: 90, handle: 120) + readings(from: 3600, minutes: 60, meat: 22, handle: 22))
        XCTAssertTrue(steps.last { $0.sample.time < 3600 + 29 * 60 }!.summary.probeIsOut)
        XCTAssertFalse(steps.last!.summary.probeIsOut)
        let before = steps.last { $0.sample.time < 3600 }!.summary.conversion
        XCTAssertEqual(steps.last!.summary.conversion, before, accuracy: 0.002)
    }

    /// The next day's reheat: cold meat in a warm oven, without docking the probe.
    func testColdMeatCountsRightAway() {
        let steps = run(readings(from: 0, minutes: 60, meat: 90, handle: 120) + readings(from: 3600, minutes: 10, meat: 5, handle: 110))
        XCTAssertFalse(steps.last { $0.sample.time < 3600 + 120 }!.summary.probeIsOut)
        let before = steps.last { $0.sample.time < 3600 }!.summary.conversion
        XCTAssertEqual(steps.last!.summary.conversion, before, accuracy: 0.002)
    }

    /// In another place the temperature differs, and that isn't a trend.
    func testAnotherPlaceStartsANewTrend() {
        let steps = run(readings(from: 0, minutes: 60, meat: 90, handle: 120) + readings(from: 3600, minutes: 3, meat: 22, handle: 22)
                        + readings(from: 3780, minutes: 10, meat: 84, handle: 120))
        let back = steps.first { $0.sample.time > 3780 && !$0.summary.probeIsOut }!
        XCTAssertNil(back.summary.secondsToTarget)
        XCTAssertGreaterThan(back.summary.forecastWait, 0)
        XCTAssertNotNil(steps.last!.summary.secondsToTarget)
    }

    func testRoomTemperatureProbeIntoColdMeatIsNotARemoval() {
        XCTAssertFalse(run(readings(from: 0, minutes: 3, meat: 22, handle: 22) + readings(from: 180, minutes: 10, meat: 4, handle: 100))
            .contains { $0.summary.probeIsOut })
    }
}
