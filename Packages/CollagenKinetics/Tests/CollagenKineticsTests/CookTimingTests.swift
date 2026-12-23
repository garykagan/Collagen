import XCTest
@testable import CollagenKinetics

final class CookTimingTests: XCTestCase {
    typealias Content = LiveActivityUpdates.Content

    let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let target = 0.5

    func at(_ seconds: TimeInterval) -> Date { start.addingTimeInterval(seconds) }

    func content(_ conversion: Double = 0.3, target: Double = 0.5, doneBy: Date? = nil,
                 cutName: String = "Brisket", probeName: String = "Flat", fahrenheit: Bool = true,
                 temperatures: [Double?] = []) -> Content {
        Content(conversion: conversion, target: target, doneBy: doneBy, cutName: cutName, probeName: probeName,
                fahrenheit: fahrenheit, temperatures: temperatures)
    }

    /// Steam for 3 h, then smoke: 5 to 90 °C in 3 h, then held at 93 °C. Calls
    /// `refresh` every 10 s, as the app does while readings come in.
    func cook(hours: Double, refresh: (_ now: Date, _ summary: CollagenSummary) -> Void) {
        var integrator = CollagenIntegrator(parameters: .default)
        for t in stride(from: 0.0, through: hours * 3600, by: 10) {
            let celsius = t < 3 * 3600 ? 5 + 85 * t / (3 * 3600) : 93
            integrator.add(ProbeSample(time: t, temperatures: Array(repeating: celsius, count: 7) + [120],
                                       inMeatSensors: [0, 1, 2, 3]))
            if let summary = integrator.summary(target: target) { refresh(at(t), summary) }
        }
    }

    // MARK: - A whole cook

    func testSavesEveryFiveMinutesOfALongCook() {
        var autosave = AutosaveSchedule()
        var saves: [Date] = []
        cook(hours: 8) { now, _ in
            guard autosave.isDue(now: now) else { return }
            autosave.saved(now: now)
            saves.append(now)
        }
        XCTAssertEqual(saves, stride(from: 0.0, through: 8 * 3600, by: 300).map(at))
    }

    func testLiveActivityKeepsUpThroughALongCook() throws {
        var updates = LiveActivityUpdates()
        var sent: [(at: Date, content: Content)] = []
        var refreshes = 0
        var reachedAt: Date?
        cook(hours: 12) { now, s in
            refreshes += 1
            let new = content(s.conversion, target: s.target, doneBy: s.secondsToTarget.map(now.addingTimeInterval))
            if s.reachedTarget, reachedAt == nil { reachedAt = now }
            if updates.shouldSend(new, now: now) {
                updates.sent(new, now: now)
                sent.append((now, new))
            }
            // What it shows is never a percent behind.
            XCTAssertEqual(Int(sent.last!.content.conversion * 100), Int(s.conversion * 100))
        }
        // It never goes stale while readings come in.
        let gaps = zip(sent.dropFirst(), sent).map { $0.at.timeIntervalSince($1.at) }
        XCTAssertLessThan(try XCTUnwrap(gaps.max()), LiveActivityUpdates.staleAfter)
        // Reaching the target shows right away.
        XCTAssertEqual(sent.first { $0.content.conversion >= target }?.at, try XCTUnwrap(reachedAt))
        // But most refreshes don't need an update.
        XCTAssertLessThan(sent.count, refreshes / 10)
    }

    // MARK: - Autosave

    func testAutosaveCountsFromTheLastSave() {
        var autosave = AutosaveSchedule()
        XCTAssertTrue(autosave.isDue(now: start))
        autosave.saved(now: start)
        autosave.saved(now: at(200)) // Saved early, for example when the app closes.
        XCTAssertFalse(autosave.isDue(now: at(499)))
        XCTAssertTrue(autosave.isDue(now: at(500)))
    }

    // MARK: - Start date

    func testStartDateIgnoresLateReadings() {
        var estimate = StartDateEstimate()
        XCTAssertNil(estimate.date)
        estimate.update(newestTime: 3600, now: at(3600 + 40)) // 40 s late.
        XCTAssertEqual(estimate.date, at(40))
        estimate.update(newestTime: 3700, now: at(3700 + 2)) // Nearly on time.
        XCTAssertEqual(estimate.date, at(2))
        // Out of range for 2 hours: the newest reading stays the same.
        estimate.update(newestTime: 3700, now: at(3700 + 7200))
        XCTAssertEqual(estimate.date, at(2))
        estimate.update(newestTime: 8 * 3600, now: at(8 * 3600 + 5))
        XCTAssertEqual(estimate.date, at(2))
    }

    // MARK: - Live Activity updates

    func testHeartbeatWhenNothingChanges() {
        var updates = LiveActivityUpdates()
        XCTAssertTrue(updates.shouldSend(content(), now: start))
        updates.sent(content(), now: start)
        XCTAssertFalse(updates.shouldSend(content(), now: at(300)))
        XCTAssertTrue(updates.shouldSend(content(), now: at(301)))
    }

    func testSendsWhatThePersonWouldNotice() {
        var updates = LiveActivityUpdates()
        updates.sent(content(0.301), now: start)
        XCTAssertFalse(updates.shouldSend(content(0.309), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.311), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, target: 0.4), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, target: 0.3), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, cutName: "Pork shoulder"), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, probeName: "Point"), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, fahrenheit: false), now: at(10)))
        XCTAssertTrue(updates.shouldSend(content(0.301, doneBy: at(3600)), now: at(10)))
    }

    func testSendsATemperatureChangeAtMostEvery30Seconds() {
        var updates = LiveActivityUpdates()
        // Frozen meat: no percent and no done time to update for. 30, 36 and 86 °F.
        updates.sent(content(0, temperatures: [-1.1, 2.2, 30]), now: start)
        // 0.2 °F more, which shows as the same number.
        XCTAssertFalse(updates.shouldSend(content(0, temperatures: [-1.1, 2.2, 30.1]), now: at(60)))
        // 87 °F.
        let warmer = content(0, temperatures: [-1.1, 2.2, 30.6])
        XCTAssertFalse(updates.shouldSend(warmer, now: at(29)))
        XCTAssertTrue(updates.shouldSend(warmer, now: at(30)))
        updates.sent(warmer, now: at(30))
        XCTAssertFalse(updates.shouldSend(content(0, temperatures: [-1.1, 2.2, 31.2]), now: at(59)))
        // A sensor that comes or goes.
        XCTAssertTrue(updates.shouldSend(content(0, temperatures: [-1.1, nil, 30.6]), now: at(60)))
        // Everything else still goes out right away.
        XCTAssertTrue(updates.shouldSend(content(0.01, temperatures: [-1.1, 2.2, 30.6]), now: at(31)))
    }

    func testAFarOffDoneTimeMayWander() {
        var updates = LiveActivityUpdates()
        // 5 h away: 5 % is 15 min.
        updates.sent(content(doneBy: at(5 * 3600)), now: start)
        XCTAssertFalse(updates.shouldSend(content(doneBy: at(5 * 3600 + 600)), now: start))
        XCTAssertTrue(updates.shouldSend(content(doneBy: at(5 * 3600 + 1200)), now: start))
        XCTAssertTrue(updates.shouldSend(content(doneBy: nil), now: start))
        // 10 min away: 2 min.
        updates.sent(content(doneBy: at(600)), now: start)
        XCTAssertFalse(updates.shouldSend(content(doneBy: at(700)), now: start))
        XCTAssertTrue(updates.shouldSend(content(doneBy: at(730)), now: start))
    }
}
