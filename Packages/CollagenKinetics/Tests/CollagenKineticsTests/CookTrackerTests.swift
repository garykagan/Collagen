import XCTest
@testable import CollagenKinetics

final class CookTrackerTests: XCTestCase {
    let p = KineticParameters.default

    /// A smoke: 5 to 68 °C in 3 h, a stall until 6 h, then up to 93 °C.
    func log(hours: Double, every step: UInt32 = 5) -> [(sequence: UInt32, celsius: Double)] {
        stride(from: UInt32(0), through: UInt32(hours * 3600), by: Int(step)).map { t in
            let h = Double(t) / 3600
            return (t, h < 3 ? 5 + 21 * h : h < 6 ? 68 + (h - 3) * 4 / 3 : min(72 + (h - 6) * 8.4, 93))
        }
    }

    func feed(_ tracker: inout CookTracker, _ points: [(sequence: UInt32, celsius: Double)]) {
        tracker.update(points: points, sequence: \.sequence) {
            ProbeSample(time: Double($0.sequence), temperatures: Array(repeating: $0.celsius, count: 7) + [120],
                        inMeatSensors: [0, 1, 2, 3])
        }
    }

    // MARK: - Log

    func testAppendingGivesTheSameResultAsReadingItAtOnce() {
        let all = log(hours: 4)
        var bit = CookTracker(parameters: p), whole = CookTracker(parameters: p)
        for n in stride(from: 1, through: all.count, by: 97) { feed(&bit, Array(all.prefix(n))) }
        feed(&bit, all)
        feed(&whole, all)
        XCTAssertEqual(bit.samples, whole.samples)
        XCTAssertEqual(bit.graphPoints, whole.graphPoints)
        XCTAssertEqual(bit.integrator.equivalentSeconds, whole.integrator.equivalentSeconds)
    }

    func testOlderPointsArrivingLaterAreCounted() {
        let all = log(hours: 4)
        var late = CookTracker(parameters: p), whole = CookTracker(parameters: p)
        feed(&late, [all.last!])
        feed(&late, all.prefix(500) + [all.last!])
        feed(&late, all)
        feed(&whole, all)
        XCTAssertEqual(late.integrator.equivalentSeconds, whole.integrator.equivalentSeconds)
        XCTAssertFalse(late.update(points: all, sequence: \.sequence) { _ in fatalError("Nothing changed") })
    }

    func testAPartlyDownloadedLogDoesNotLookDone() {
        // Reopening the app late in a cook: the first hour is in, the rest missing.
        let all = log(hours: 8.5)
        var partial = CookTracker(parameters: p), whole = CookTracker(parameters: p)
        feed(&partial, all.prefix(500) + [all.last!])
        feed(&whole, all)
        XCTAssertLessThan(whole.integrator.limitingConversion!, 0.4)
        XCTAssertLessThan(partial.integrator.limitingConversion!, 0.4)
    }

    // MARK: - The cook's window

    func testReadingsAfterTheEndDoNotCount() {
        let all = log(hours: 8)
        var tracker = CookTracker(parameters: p)
        feed(&tracker, all.filter { $0.sequence <= 7 * 3600 })
        let atEnd = tracker.integrator.limitingConversion!
        tracker.setWindow(start: 0, end: tracker.newestTime)
        feed(&tracker, all)
        XCTAssertEqual(tracker.integrator.limitingConversion!, atEnd, accuracy: 1e-12)
        XCTAssertEqual(tracker.samples.last?.time, 7 * 3600)
        XCTAssertEqual(tracker.newestTime, 8 * 3600)
        // Carrying on counts what came in between.
        tracker.setWindow(start: 0, end: nil)
        XCTAssertGreaterThan(tracker.integrator.limitingConversion!, atEnd)
    }

    func testANewCookOnTheSameLogStartsFromZero() {
        var tracker = CookTracker(parameters: p)
        feed(&tracker, log(hours: 7))
        tracker.setWindow(start: 7 * 3600, end: nil)
        XCTAssertEqual(tracker.integrator.limitingConversion!, 0)
        feed(&tracker, log(hours: 8))
        XCTAssertEqual(tracker.graphPoints.first?.time, 7 * 3600)
        XCTAssertGreaterThan(tracker.integrator.limitingConversion!, 0)
    }

    // MARK: - Saving

    func testSavedSamplesScoreLikeTheCook() {
        var tracker = CookTracker(parameters: p)
        feed(&tracker, log(hours: 8.5))
        let record = CookRecord(date: .now, name: "", samples: tracker.samplesToSave)
        XCTAssertEqual(record.samples.last, tracker.samples.last)
        XCTAssertLessThan(record.samples.count, 520)
        XCTAssertEqual(record.conversion(parameters: p)!, tracker.integrator.limitingConversion!, accuracy: 1e-4)
    }

    func testOnlyAWarmCookIsWorthSaving() {
        var tracker = CookTracker(parameters: p)
        feed(&tracker, log(hours: 1)) // Up to 26 °C.
        XCTAssertFalse(tracker.isWorthSaving)
        feed(&tracker, log(hours: 2)) // Up to 47 °C.
        XCTAssertTrue(tracker.isWorthSaving)
    }

    // MARK: - Download

    func testDownloadIsCompleteNearTheEnd() {
        var d = LogDownload()
        XCTAssertNotNil(d.percent)
        d.update(percent: 0, newestTime: 1000)
        XCTAssertEqual(d.percent, 0)
        d.update(percent: 60, newestTime: 1005)
        XCTAssertEqual(d.percent, 60)
        d.update(percent: 99, newestTime: 1010)
        XCTAssertNil(d.percent)
        // Back in range after half an hour away.
        d.update(percent: 90, newestTime: 2800)
        XCTAssertEqual(d.percent, 90)
    }

    func testDownloadWaitsWhileOutOfRangeButNotForMissingReadings() {
        var d = LogDownload()
        d.update(percent: 40, newestTime: 1000)
        for _ in 0..<1000 { d.update(percent: 40, newestTime: 1000) }
        XCTAssertEqual(d.percent, 40, "Out of range: no new readings, so still waiting")
        d.update(percent: 40, newestTime: 1200)
        XCTAssertNil(d.percent, "Readings arrive but the download doesn't move: the rest is gone")
        d.update(percent: 41, newestTime: 1400)
        XCTAssertNil(d.percent, "Creeps up from new readings alone")
        d.update(percent: 30, newestTime: 3000)
        XCTAssertEqual(d.percent, 30, "A new gap")
    }
}

final class ActiveCookTests: XCTestCase {
    func summary(_ conversion: Double, eta: TimeInterval?) -> CollagenSummary {
        CollagenSummary(limitingSensor: 0, conversion: conversion, equivalentHoursAtReference: 0,
                        limitingTemperature: 90, target: 0.5, secondsToTarget: eta)
    }

    func testEachAlertGoesOutOnce() {
        var a = CookAlerts()
        XCTAssertNil(a.check(summary(0.1, eta: nil)))
        XCTAssertNil(a.check(summary(0.3, eta: 7200)))
        XCTAssertEqual(a.check(summary(0.45, eta: 600)), .soon(secondsToTarget: 600))
        XCTAssertNil(a.check(summary(0.46, eta: 500)))
        XCTAssertEqual(a.check(summary(0.5, eta: 0)), .done(conversion: 0.5))
        XCTAssertNil(a.check(summary(0.51, eta: 0)))
        XCTAssertNil(a.check(summary(0.49, eta: 60)))
    }

    func testDoneAlertGoesOutWhenThePercentShownIsTheTarget() {
        var a = CookAlerts()
        a.settle(summary(0.3, eta: 600))
        XCTAssertNil(a.check(summary(0.4949, eta: 30)))
        XCTAssertEqual(a.check(summary(0.4951, eta: 0)), .done(conversion: 0.4951))
    }

    func testAChangedTargetDoesNotAlertButCanLater() {
        var a = CookAlerts()
        a.settle(summary(0.6, eta: 0))
        XCTAssertNil(a.check(summary(0.6, eta: 0)))
        a.settle(summary(0.3, eta: 7200))
        XCTAssertEqual(a.check(summary(0.5, eta: 0)), .done(conversion: 0.5))
    }

    func testSentAlertsSurviveARestart() throws {
        var cook = ActiveCook(sessionID: 7)
        _ = cook.alerts.check(summary(0.5, eta: 0))
        var restored = try JSONDecoder().decode(ActiveCook.self, from: JSONEncoder().encode(cook))
        XCTAssertEqual(restored, cook)
        XCTAssertNil(restored.alerts.check(summary(0.5, eta: 0)))
    }

    func testResumesARecentRunningCook() {
        let now = Date()
        var cook = ActiveCook(sessionID: 7, now: now.addingTimeInterval(-3600))
        XCTAssertTrue(cook.shouldResume(now: now))
        cook.lastSeen = now.addingTimeInterval(-25 * 3600)
        XCTAssertFalse(cook.shouldResume(now: now))
        cook.lastSeen = now
        cook.end = 100
        XCTAssertFalse(cook.shouldResume(now: now))
    }
}

final class CookArchiveTests: XCTestCase {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func record(_ name: String, age: TimeInterval = 0) -> CookRecord {
        CookRecord(date: Date(timeIntervalSince1970: 1_000_000 - age), name: name,
                   samples: [ProbeSample(time: 60, temperatures: Array(repeating: 71.5, count: 8), inMeatSensors: [0, 1])])
    }

    func testSavingAgainReplacesTheCook() throws {
        let archive = CookArchive(directory: folder)
        var a = record("A"), b = record("B", age: 100)
        try archive.save(b)
        try archive.save(a)
        a.doneness = .perfect
        a.juiciness = .dry
        try archive.save(a)
        XCTAssertEqual(archive.load(), [a, b])
        b.notes = "x"
        try archive.delete(a.id)
        XCTAssertEqual(archive.load().map(\.id), [b.id])
    }

    func testReadsCooksSavedWithoutJuiciness() throws {
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(record("A"))) as? [String: Any])
        json["juiciness"] = nil
        json["doneness"] = "perfect"
        let old = try JSONDecoder().decode(CookRecord.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(old.doneness, .perfect)
        XCTAssertNil(old.juiciness)
    }

    func testHighestCoreTemperature() {
        func sample(_ time: TimeInterval, _ temperatures: [Double]) -> ProbeSample {
            ProbeSample(time: time, temperatures: temperatures, inMeatSensors: [0, 1])
        }
        var cook = record("A")
        // The third sensor is the hottest, but outside the meat.
        cook.samples = [sample(0, [60, 65, 120]), sample(60, [92, 90, 120]), sample(120, [22, 21, 23]), sample(180, [85, 88, 120])]
        XCTAssertEqual(cook.highestCoreTemperature, 90)
        cook.samples = []
        XCTAssertNil(cook.highestCoreTemperature)
    }

    func testRecordedTime() {
        func sample(_ time: TimeInterval) -> ProbeSample {
            ProbeSample(time: time, temperatures: [60], inMeatSensors: [0])
        }
        var cook = record("A")
        // The second cook on a probe that wasn't docked doesn't start at 0.
        cook.samples = [sample(600), sample(660), sample(4200)]
        XCTAssertEqual(cook.recordedTime, 3600)
        cook.samples = []
        XCTAssertNil(cook.recordedTime)
    }

    func testAFailedSaveThrows() throws {
        try Data().write(to: folder) // A file where the folder should be.
        XCTAssertThrowsError(try CookArchive(directory: folder).save(record("A")))
    }

    func testCSV() {
        XCTAssertEqual(record("A").csv, "time_s,T1,T2,T3,T4,T5,T6,T7,T8,in_meat_count\n60,"
            + Array(repeating: "71.50", count: 8).joined(separator: ",") + ",2\n")
        XCTAssertEqual(record("Point/flat: 12/21").csvFileName, "Point-flat- 12-21.csv")
        XCTAssertEqual(record("").csvFileName, "Cook.csv")
    }
}
