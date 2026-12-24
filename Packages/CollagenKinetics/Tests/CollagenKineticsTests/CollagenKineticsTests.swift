import XCTest
@testable import CollagenKinetics

final class CollagenKineticsTests: XCTestCase {
    let p = KineticParameters.default

    /// Samples every `step` seconds, all eight sensors at `temps(t)`.
    func samples(hours: Double, step: Double = 60, inMeat: [Int] = [0, 1, 2, 3, 4],
                 temps: (Double) -> [Double]) -> [ProbeSample] {
        stride(from: 0.0, through: hours * 3600, by: step).map {
            ProbeSample(time: $0, temperatures: temps($0), inMeatSensors: inMeat)
        }
    }

    func testRelativeRateIsOneAtReference() {
        XCTAssertEqual(p.relativeRate(atCelsius: 90), 1, accuracy: 1e-12)
    }

    func testArrheniusRatios() {
        XCTAssertEqual(p.relativeRate(atCelsius: 100), 1.94579, accuracy: 1e-4)
        XCTAssertEqual(p.relativeRate(atCelsius: 80), 0.494916, accuracy: 1e-5)
        XCTAssertEqual(p.relativeRate(atCelsius: 70), 0.235104, accuracy: 1e-5)
    }

    func testDefaultReproducesAnchor() {
        // 9.5 h at 90 °C → 80 % (the fit the default rate comes from).
        var integ = CollagenIntegrator(parameters: p)
        integ.add(contentsOf: samples(hours: 9.5) { _ in Array(repeating: 90, count: 8) })
        let s = integ.summary(target: 0.95)!
        XCTAssertEqual(s.conversion, 0.8, accuracy: 1e-6)
        XCTAssertEqual(s.equivalentHoursAtReference, 9.5, accuracy: 1e-6)
    }

    func testStepProfile() {
        // 2 h at 80 °C then 3 h at 90 °C → 3.98983 equivalent hours, 49.13 %.
        var integ = CollagenIntegrator(parameters: p)
        integ.add(contentsOf: samples(hours: 5, step: 1) { t in
            Array(repeating: t < 7200 ? 80 : 90, count: 8)
        })
        let s = integ.summary(target: 0.95)!
        XCTAssertEqual(s.equivalentHoursAtReference, 3.98983, accuracy: 1e-3)
        XCTAssertEqual(s.conversion, 0.49132, accuracy: 1e-3)
    }

    func testLimitingSensorIsColdestInMeatSensor() {
        // T1 core 70 °C, T2–T5 warmer, T6–T8 outside the meat and hot.
        var integ = CollagenIntegrator(parameters: p)
        integ.add(contentsOf: samples(hours: 1, inMeat: [0, 1, 2, 3, 4]) { _ in
            [70, 72, 74, 78, 85, 120, 130, 125]
        })
        let s = integ.summary(target: 0.5)!
        XCTAssertEqual(s.limitingSensor, 0)
        XCTAssertEqual(s.limitingTemperature, 70)
        XCTAssertLessThan(s.conversion, integ.conversion(sensor: 6))
    }

    func testForecastAtConstantTemperature() {
        // From zero at 90 °C, reaching 79.5 %, which shows as 80 %, takes 9.354 h.
        // Ten minutes are done.
        var integ = CollagenIntegrator(parameters: p)
        for t in stride(from: 0.0, through: 600, by: 60) {
            integ.add(ProbeSample(time: t, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
        }
        let s = integ.summary(target: 0.8)!
        XCTAssertEqual(s.secondsToTarget!, -log(1 - 0.795) / log(5) * 9.5 * 3600 - 600, accuracy: 1)
    }

    func testNoForecastDuringWarmUp() {
        // Meat that just went in: holding its temperature would promise days.
        var integ = CollagenIntegrator(parameters: p)
        for t in stride(from: 0.0, to: CollagenIntegrator.forecastWarmUp, by: 30) {
            integ.add(ProbeSample(time: t, temperatures: Array(repeating: 45, count: 8), inMeatSensors: [0]))
        }
        XCTAssertNil(integ.summary(target: 0.5)!.secondsToTarget)
    }

    func testForecastNilWhenCold() {
        var integ = CollagenIntegrator(parameters: p)
        for t in stride(from: 0.0, through: 600, by: 60) {
            integ.add(ProbeSample(time: t, temperatures: Array(repeating: -150, count: 8), inMeatSensors: [0]))
        }
        XCTAssertNil(integ.summary(target: 0.8)!.secondsToTarget)
    }

    func testOutOfOrderSampleIgnored() {
        var integ = CollagenIntegrator(parameters: p)
        integ.add(ProbeSample(time: 100, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
        integ.add(ProbeSample(time: 50, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
        XCTAssertEqual(integ.equivalentSeconds[0], 0)
        XCTAssertEqual(integ.lastSample?.time, 100)
    }

    func testGapIsBridgedAndCounted() {
        var integ = CollagenIntegrator(parameters: p)
        integ.add(ProbeSample(time: 0, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
        integ.add(ProbeSample(time: 3600, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]))
        XCTAssertEqual(integ.equivalentSeconds[0], 3600, accuracy: 1e-9)
        XCTAssertEqual(integ.bridgedGapSeconds, 3600)
    }

    func testGapFollowsAStraightLineOfTemperature() {
        // Averaging only the ends of a long warm-up counts it more than twice.
        func warmUp(every step: Double) -> Double {
            var integ = CollagenIntegrator(parameters: p)
            integ.add(contentsOf: samples(hours: 2, step: step) { t in Array(repeating: 25 + 60 * t / 7200, count: 8) })
            return integ.equivalentSeconds[0]
        }
        XCTAssertEqual(warmUp(every: 7200), warmUp(every: 5), accuracy: warmUp(every: 5) * 0.001)
    }

    func testParameterLimits() {
        XCTAssertTrue(p.isWithinLimits)
        XCTAssertFalse(KineticParameters(activationEnergy: 875_000, referenceRatePerHour: 0.17, referenceTemperature: 90).isWithinLimits)
        XCTAssertFalse(KineticParameters(activationEnergy: 75_000, referenceRatePerHour: 0, referenceTemperature: 90).isWithinLimits)
    }

    func testCalibrationUsesMedianOfPerfectCooks() {
        func cook(hoursAt90: Double, _ d: Doneness) -> CookRecord {
            CookRecord(date: .now, name: "", samples: [
                ProbeSample(time: 0, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
                ProbeSample(time: hoursAt90 * 3600, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
            ], doneness: d)
        }
        let records = [cook(hoursAt90: 3, .perfect), cook(hoursAt90: 5, .perfect), cook(hoursAt90: 4, .perfect), cook(hoursAt90: 1, .tough)]
        let target = Calibration.suggestedTarget(for: CutProfile.brisket.id, records: records, parameters: p)!
        XCTAssertEqual(target, p.conversion(equivalentSeconds: 4 * 3600), accuracy: 1e-9)
    }

    func testCalibrationIgnoresJuiciness() {
        func cook(_ juiciness: Juiciness?) -> CookRecord {
            CookRecord(date: .now, name: "", samples: [
                ProbeSample(time: 0, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
                ProbeSample(time: 4 * 3600, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
            ], doneness: .perfect, juiciness: juiciness)
        }
        func target(_ juiciness: Juiciness?) -> Double? {
            Calibration.suggestedTarget(for: CutProfile.brisket.id, records: [cook(juiciness)], parameters: p)
        }
        XCTAssertNotNil(target(nil))
        XCTAssertEqual(target(.dry), target(nil))
        XCTAssertEqual(target(.juicy), target(nil))
    }

    func testCalibrationBracketsToughAndOverdone() {
        func cook(hoursAt90: Double, _ d: Doneness) -> CookRecord {
            CookRecord(date: .now, name: "", samples: [
                ProbeSample(time: 0, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
                ProbeSample(time: hoursAt90 * 3600, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
            ], doneness: d)
        }
        let records = [cook(hoursAt90: 2, .tough), cook(hoursAt90: 6, .overdone)]
        let target = Calibration.suggestedTarget(for: CutProfile.brisket.id, records: records, parameters: p)!
        XCTAssertEqual(target, p.conversion(equivalentSeconds: 4 * 3600), accuracy: 1e-9)
    }
}
