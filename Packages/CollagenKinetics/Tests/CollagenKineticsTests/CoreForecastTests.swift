import XCTest
@testable import CollagenKinetics

final class CoreForecastTests: XCTestCase {
    /// Two in-meat sensors warming at different speeds in a 110 °C cooker.
    func heating(minutes: Int) -> CollagenIntegrator {
        var integrator = CollagenIntegrator(parameters: .default)
        for m in 0...minutes {
            let t = Double(m) * 60
            let inside = 50 + 0.4 * Double(m)
            let outside = 70 + 0.3 * Double(m)
            integrator.add(ProbeSample(time: t,
                                       temperatures: [inside, outside, outside, outside, 105, 110, 110, 110],
                                       inMeatSensors: [0, 1, 2, 3]))
        }
        return integrator
    }

    func testStartsAtTheColdestSensorAndWarmsTowardTheCeiling() {
        let integrator = heating(minutes: 30)
        let forecast = integrator.coreForecast(for: 4 * 3600, step: 300)
        XCTAssertEqual(forecast.first!.time, 30 * 60)
        XCTAssertEqual(forecast.last!.time, 30 * 60 + 4 * 3600)
        XCTAssertEqual(forecast.first!.celsius, 62, accuracy: 1)
        for (a, b) in zip(forecast, forecast.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.celsius, a.celsius)
        }
        // Wet meat stops near boiling, whatever the cooker does.
        XCTAssertLessThanOrEqual(forecast.last!.celsius, TemperatureTrend.wetMeatLimit + 0.001)
    }

    func testConversionRisesFromNowToTheTargetAtTheEstimatedTime() {
        let integrator = heating(minutes: 30)
        let target = 0.5
        let eta = integrator.summary(target: target)!.secondsToTarget!
        let forecast = integrator.coreForecast(for: eta, step: 300)
        XCTAssertEqual(forecast.first!.conversion, integrator.limitingConversion!, accuracy: 1e-12)
        for (a, b) in zip(forecast, forecast.dropFirst()) {
            XCTAssertGreaterThanOrEqual(b.conversion, a.conversion)
        }
        XCTAssertEqual(forecast.last!.conversion, TargetRule.doneConversion(for: target), accuracy: 0.0001)
    }

    func testLimitingConversionMatchesTheSummary() {
        let integrator = heating(minutes: 30)
        XCTAssertEqual(integrator.limitingConversion!, integrator.summary(target: 0.5)!.conversion, accuracy: 1e-12)
    }

    func testEmptyWithoutSamples() {
        let integrator = CollagenIntegrator(parameters: .default)
        XCTAssertTrue(integrator.coreForecast(for: 3600, step: 60).isEmpty)
        XCTAssertNil(integrator.limitingConversion)
    }
}
