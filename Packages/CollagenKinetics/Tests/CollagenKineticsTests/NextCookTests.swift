import XCTest
@testable import CollagenKinetics

final class NextCookTests: XCTestCase {
    private let p = KineticParameters.default
    private let brisket = CutProfile.brisket // Target 50 %.

    /// A cook at one temperature that ends with `conversion`.
    private func cook(_ conversion: Double, _ doneness: Doneness?, _ juiciness: Juiciness? = nil, at celsius: Double = 90,
                      cutID: String = "brisket") -> CookRecord {
        let seconds = p.equivalentSeconds(forConversion: conversion) / p.relativeRate(atCelsius: celsius)
        let samples = [0, seconds].map {
            ProbeSample(time: $0, temperatures: Array(repeating: celsius, count: 8), inMeatSensors: [0])
        }
        return CookRecord(date: .now, name: "", cutID: cutID, samples: samples, doneness: doneness, juiciness: juiciness)
    }

    private func suggestion(_ records: [CookRecord], target: Double = 0.5) -> TargetSuggestion? {
        Calibration.suggestion(for: CutProfile(id: "brisket", name: "", target: target), records: records, parameters: p)
    }

    func testOneToughCookSuggestsALittleMore() throws {
        let s = try XCTUnwrap(suggestion([cook(0.5, .tough)]))
        XCTAssertTrue(s.isFirstGuess)
        XCTAssertEqual(s.target, 0.565, accuracy: 0.001)
        // Using it doesn't move it further.
        XCTAssertEqual(try XCTUnwrap(suggestion([cook(0.5, .tough)], target: s.target)).target, s.target, accuracy: 1e-9)
    }

    func testOneOverdoneCookSuggestsALittleLess() throws {
        let s = try XCTUnwrap(suggestion([cook(0.5, .overdone)]))
        XCTAssertTrue(s.isFirstGuess)
        XCTAssertEqual(s.target, 0.439, accuracy: 0.001)
    }

    func testACookThatMissedItsTargetDoesNotChangeIt() {
        XCTAssertEqual(suggestion([cook(0.3, .tough)])?.target, 0.5)
        XCTAssertEqual(suggestion([cook(0.8, .overdone)])?.target, 0.5)
    }

    func testAFirstGuessStaysWithinLimits() throws {
        XCTAssertEqual(try XCTUnwrap(suggestion([cook(0.97, .tough)])).target, 0.95, accuracy: 1e-9)
        XCTAssertEqual(try XCTUnwrap(suggestion([cook(0.01, .overdone)])).target, 0.05, accuracy: 1e-9)
    }

    func testBetterRatingsReplaceTheFirstGuess() throws {
        let perfect = try XCTUnwrap(suggestion([cook(0.5, .tough), cook(0.6, .perfect)]))
        XCTAssertFalse(perfect.isFirstGuess)
        XCTAssertEqual(perfect.target, 0.6, accuracy: 1e-9)
        let between = try XCTUnwrap(suggestion([cook(0.4, .tough), cook(0.6, .overdone)]))
        XCTAssertFalse(between.isFirstGuess)
        XCTAssertTrue((0.4...0.6).contains(between.target))
    }

    func testOnlyTheSameCutCounts() {
        XCTAssertNil(suggestion([cook(0.5, .tough, cutID: "pork-shoulder"), cook(0.5, nil, .dry)]))
    }

    func testADryCookSuggestsACoolerOne() throws {
        let record = cook(0.5, .perfect, .dry, at: 94)
        let next = try XCTUnwrap(NextCook(after: record, cut: brisket, records: [record], parameters: p))
        guard case .cookCooler(let core, let timeFactor)? = next.moisture else { return XCTFail() }
        XCTAssertEqual(core, 89)
        XCTAssertEqual(timeFactor, 1.4, accuracy: 0.05)
        XCTAssertEqual(try XCTUnwrap(next.target).target, 0.5, accuracy: 1e-9)
    }

    func testOtherAdviceForDryMeat() {
        func moisture(_ record: CookRecord) -> NextCook.Moisture? {
            NextCook(after: record, cut: brisket, records: [record], parameters: p)?.moisture
        }
        XCTAssertEqual(moisture(cook(0.8, .overdone, .dry, at: 95)), .changeTargetFirst)
        XCTAssertEqual(moisture(cook(0.5, .perfect, .dry, at: 80)), .notFromHeat)
        XCTAssertNil(moisture(cook(0.5, .perfect, .juicy, at: 95)))
        XCTAssertNil(moisture(cook(0.5, .tough, at: 95)))
    }

    func testJuicinessAloneGivesNoTarget() throws {
        let other = cook(0.6, .perfect)
        let dry = cook(0.5, nil, .dry, at: 94)
        let next = try XCTUnwrap(NextCook(after: dry, cut: brisket, records: [other, dry], parameters: p))
        XCTAssertNil(next.target)
        XCTAssertNotNil(next.moisture)
        XCTAssertNil(NextCook(after: cook(0.5, nil), cut: brisket, records: [other], parameters: p))
    }
}
