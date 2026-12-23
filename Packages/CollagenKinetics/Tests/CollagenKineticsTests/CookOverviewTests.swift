import XCTest
import CollagenKinetics

final class CookOverviewTests: XCTestCase {
    typealias Cook = CookOverview.Cook

    let done = Cook(name: "Flat", reachedTarget: true, secondsToTarget: 0)

    func running(_ name: String, _ seconds: TimeInterval?) -> Cook {
        Cook(name: name, reachedTarget: false, secondsToTarget: seconds)
    }

    func testNeedsTwoCooks() {
        XCTAssertNil(CookOverview([]))
        XCTAssertNil(CookOverview([running("Flat", 60)]))
    }

    func testTheLastOneDecides() throws {
        let overview = try XCTUnwrap(CookOverview([running("Flat", 3600), running("Point", 7200), done]))
        XCTAssertEqual(overview.status, .lastDone(name: "Point", seconds: 7200))
        XCTAssertEqual(overview.reached, 1)
        XCTAssertEqual(overview.total, 3)
    }

    func testNoEstimateForAllWhileOneHasNone() throws {
        let overview = try XCTUnwrap(CookOverview([running("Flat", 3600), running("Point", nil)]))
        XCTAssertEqual(overview.status, .noEstimate(names: ["Point"]))
        XCTAssertEqual(overview.reached, 0)
    }

    func testAllReached() throws {
        // A cook past its target may have no estimate anymore.
        let other = Cook(name: "Point", reachedTarget: true, secondsToTarget: nil)
        let overview = try XCTUnwrap(CookOverview([done, other]))
        XCTAssertEqual(overview.status, .allReached)
        XCTAssertEqual(overview.reached, 2)
    }
}
