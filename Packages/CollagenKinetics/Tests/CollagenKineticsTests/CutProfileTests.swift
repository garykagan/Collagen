import XCTest
@testable import CollagenKinetics

final class CutProfileTests: XCTestCase {
    private func cook(_ cutID: String, hoursAt90: Double, _ d: Doneness) -> CookRecord {
        CookRecord(date: .now, name: "", cutID: cutID, samples: [
            ProbeSample(time: 0, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
            ProbeSample(time: hoursAt90 * 3600, temperatures: Array(repeating: 90, count: 8), inMeatSensors: [0]),
        ], doneness: d)
    }

    func testRatingsOnlyCalibrateTheirOwnCut() throws {
        let p = KineticParameters.default
        let records = [cook("brisket", hoursAt90: 5, .perfect), cook("pork-shoulder", hoursAt90: 2, .perfect)]
        let brisket = try XCTUnwrap(Calibration.suggestedTarget(for: "brisket", records: records, parameters: p))
        let pork = try XCTUnwrap(Calibration.suggestedTarget(for: "pork-shoulder", records: records, parameters: p))
        XCTAssertEqual(brisket, p.conversion(equivalentSeconds: 5 * 3600), accuracy: 1e-9)
        XCTAssertEqual(pork, p.conversion(equivalentSeconds: 2 * 3600), accuracy: 1e-9)
        XCTAssertNil(Calibration.suggestedTarget(for: "lamb-shoulder", records: records, parameters: p))
    }

    func testCooksSavedBeforeCutsAreBriskets() throws {
        let original = cook("pork-shoulder", hoursAt90: 2, .perfect)
        let data = try JSONEncoder().encode(original)
        XCTAssertEqual(try JSONDecoder().decode(CookRecord.self, from: data), original)

        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json.removeValue(forKey: "cutID")
        let old = try JSONDecoder().decode(CookRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.cutID, CutProfile.brisket.id)
        XCTAssertEqual(old.samples, original.samples)
    }

    func testMergeKeepsSavedTargetsAndCustomCuts() {
        let custom = CutProfile(name: "Goat leg", target: 0.45)
        let merged = CutProfile.merged(saved: [CutProfile(id: "brisket", name: "Old name", target: 0.6), custom])
        XCTAssertEqual(merged.count, CutProfile.builtIns.count + 1)
        XCTAssertEqual(merged.first, CutProfile(id: "brisket", name: "Brisket", target: 0.6))
        XCTAssertEqual(merged.last, custom)
        XCTAssertNil(custom.builtIn)
        XCTAssertEqual(CutProfile.merged(saved: []), CutProfile.builtIns)
    }

    func testBuiltInIDsAreUnique() {
        XCTAssertEqual(Set(CutProfile.builtIns.map(\.id)).count, CutProfile.builtIns.count)
    }
}
