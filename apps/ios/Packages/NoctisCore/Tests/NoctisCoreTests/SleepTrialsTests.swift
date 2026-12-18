import Foundation
import XCTest
@testable import NoctisCore

final class SleepTrialsTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func night(_ d: Int, quiet: Double) -> SleepNight {
        SleepNightFixtures.quietNight(start: date(d - 1, 23), quietHours: quiet)
    }

    func testAPromiseBelongsToTheNextNight() {
        let nights = [night(16, quiet: 7), night(17, quiet: 7)]
        XCTAssertEqual(SleepTrials.night(for: date(15, 21), in: nights)?.id, nights[0].id)
        XCTAssertEqual(SleepTrials.night(for: date(16, 22, 30), in: nights)?.id, nights[1].id)
        // Tapped in bed, a few minutes after Start sleep.
        XCTAssertEqual(SleepTrials.night(for: date(16, 23, 20), in: nights)?.id, nights[1].id)
        XCTAssertNil(SleepTrials.night(for: date(17, 21), in: nights))
    }

    func testPendingUntilItsNightArrives() {
        let nights = [night(16, quiet: 7)]
        let promises = ["settle": [date(16, 21)]]
        XCTAssertTrue(SleepTrials.pending("settle", promises: promises, nights: nights, now: date(16, 22)))
        XCTAssertFalse(SleepTrials.pending("settle", promises: ["settle": [date(15, 21)]], nights: nights, now: date(16, 8)))
        XCTAssertFalse(SleepTrials.pending("room", promises: promises, nights: nights, now: date(16, 22)))
    }

    func testAnEarlierBedtimeThatWorks() {
        let others = [12, 13, 14, 16].map { night($0, quiet: 6.5) }
        let tried = [night(15, quiet: 8), night(17, quiet: 7.5)]
        let promises = ["bedtime": [date(14, 20), date(16, 20)]]
        let r = SleepTrials.results(promises: promises, tips: [:], nights: others + tried, feelings: [:]).first!
        XCTAssertEqual(r.verdict, .helped)
        XCTAssertEqual(r.tried, 2)
        XCTAssertEqual(r.line, "On the 2 nights you tried it you were in bed 7 h 45 min, against 6 h 30 min on other nights. It works for you. Keep it.")
    }

    func testTooSoonWithFewNights() {
        let nights = [night(15, quiet: 7), night(16, quiet: 7), night(17, quiet: 8)]
        let r = SleepTrials.results(promises: ["more": [date(16, 20)]], tips: [:], nights: nights, feelings: [:]).first!
        XCTAssertEqual(r.verdict, .tooSoon)
        XCTAssertEqual(r.tried, 1)
    }

    func testFeelingsDecideTheCoffeeTip() {
        let nights = (12...17).map { night($0, quiet: 7.5) }
        var feelings: [UUID: MorningFeeling] = [:]
        for (i, n) in nights.enumerated() { feelings[n.id] = i >= 4 ? .great : .meh }
        let promises = ["quality": [date(15, 20), date(16, 20)]]
        let r = SleepTrials.results(promises: promises, tips: [:], nights: nights, feelings: feelings).first!
        XCTAssertEqual(r.verdict, .helped)
        XCTAssertTrue(r.line.hasPrefix("On the 2 nights you tried it you woke up feeling great, against meh on other nights."))
    }

    func testBedtimeFollowsTheGoal() {
        let alarm = date(18, 7)
        XCTAssertEqual(SleepCoach.bedtime(before: alarm, nights: [], goal: 8 * 3600), date(17, 22, 45))
    }
}
