import XCTest
@testable import CollagenKinetics

/// Plays the simulated probe's cook through the tracker, as the app does.
final class SimulatedCookTests: XCTestCase {
    let demo = SimulatedCook.steamThenSmoke

    func testConversionPassesTheTargetWhileSmoking() throws {
        var tracker = CookTracker(parameters: .default)
        let log = Array(UInt32(0)..<UInt32(demo.samples.count))
        tracker.update(points: log, sequence: { $0 }) { demo.sample(at: Int($0)) }

        let points = tracker.graphPoints
        for (a, b) in zip(points, points.dropFirst()) { XCTAssertGreaterThanOrEqual(b.conversion, a.conversion) }
        let done = try XCTUnwrap(points.first { $0.conversion >= CutProfile.brisket.target })
        XCTAssertGreaterThan(done.time, 4 * 3600)
        XCTAssertLessThan(done.time, 8 * 3600)
        XCTAssertTrue(tracker.isWorthSaving)
    }

    func testTimeKeepsRunningAfterTheEnd() {
        let n = demo.samples.count
        XCTAssertEqual(demo.sample(at: n + 100).time, Double(n + 100) * 60)
        XCTAssertEqual(demo.sample(at: n + 100).temperatures, demo.samples[n - 1].temperatures)
    }
}
