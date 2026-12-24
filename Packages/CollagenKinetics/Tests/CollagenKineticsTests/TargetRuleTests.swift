import XCTest
@testable import CollagenKinetics

final class TargetRuleTests: XCTestCase {
    /// What the app shows, as in `Units.percent`.
    private func shown(_ fraction: Double) -> String { String(format: "%.0f", fraction * 100) }

    func testReachedExactlyWhenThePercentShownIsTheTarget() {
        for target in [0.05, 0.4, 0.496, 0.5, 0.504, 0.68, 0.99] {
            for step in 0..<2000 {
                // Between the exact halves, where rounding could go either way.
                let conversion = (Double(step) + 0.5) / 2000
                XCTAssertEqual(TargetRule.isReached(conversion, target: target),
                               Int(shown(conversion))! >= Int(shown(target))!, "\(conversion) of \(target)")
            }
        }
    }

    func testEstimateEndsWhenTheSummarySaysReached() {
        // 90 °C throughout: the estimate runs out as the target is reached.
        var integrator = CollagenIntegrator(parameters: .default)
        var t = 0.0
        while true {
            integrator.add(ProbeSample(time: t, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
            let summary = integrator.summary(target: 0.5)!
            if t >= CollagenIntegrator.forecastWarmUp {
                XCTAssertEqual(summary.reachedTarget, summary.secondsToTarget! <= 0, "at \(t) s")
            }
            if summary.reachedTarget { break }
            t += 60
        }
        XCTAssertEqual(t / 3600, 4.03, accuracy: 0.02)
    }
}
