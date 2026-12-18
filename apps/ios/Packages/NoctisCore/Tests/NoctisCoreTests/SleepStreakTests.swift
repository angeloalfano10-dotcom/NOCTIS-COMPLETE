import Foundation
import XCTest
@testable import NoctisCore

final class SleepStreakTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// A night ending on the morning of `day`, `hours` long, starting the evening before.
    private func night(ending day: Int, hours: Double) -> SleepNight {
        let end = date(day, 7)
        return SleepNight(start: end.addingTimeInterval(-hours * 3600), end: end, epochs: [])
    }

    private let goal: TimeInterval = 7.5 * 3600

    func testNoNightsNoStreak() {
        let s = SleepStreak.build(nights: [], goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(s.current, 0)
        XCTAssertEqual(s.best, 0)
        XCTAssertEqual(s.week.count, 7)
        XCTAssertEqual(s.week.last?.mark, .today)
        XCTAssertEqual(s.headline, "Start a streak tonight.")
    }

    func testCountsNightsInARowUpToThisMorning() {
        let nights = [night(ending: 18, hours: 8), night(ending: 17, hours: 7.6), night(ending: 16, hours: 7.9),
                      night(ending: 15, hours: 6)]
        let s = SleepStreak.build(nights: nights, goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(s.current, 3)
        XCTAssertTrue(s.grewToday)
        XCTAssertEqual(s.week.map(\.mark), [.none, .none, .none, .short, .hit, .hit, .hit])
        XCTAssertEqual(s.headline, "3 nights in a row")
    }

    func testTodayNotTrackedYetKeepsTheStreak() {
        let nights = [night(ending: 17, hours: 8), night(ending: 16, hours: 8)]
        let s = SleepStreak.build(nights: nights, goal: goal, today: date(18, 15), calendar: utc)
        XCTAssertEqual(s.current, 2)
        XCTAssertFalse(s.grewToday)
        XCTAssertEqual(s.week.last?.mark, .today)
        XCTAssertEqual(s.nudge, "Spend 7 h 30 min in bed tonight to make it 3.")
    }

    func testAShortNightResetsIt() {
        let nights = [night(ending: 18, hours: 5), night(ending: 17, hours: 8), night(ending: 16, hours: 8)]
        let s = SleepStreak.build(nights: nights, goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(s.current, 0)
        XCTAssertEqual(s.best, 2)
        XCTAssertEqual(s.headline, "Streak reset. Tonight starts a new one.")
    }

    func testAMissedDayBreaksIt() {
        let nights = [night(ending: 18, hours: 8), night(ending: 16, hours: 8), night(ending: 15, hours: 8)]
        let s = SleepStreak.build(nights: nights, goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(s.current, 1)
        XCTAssertEqual(s.best, 2)
    }

    func testFiveMinutesShortStillCounts() {
        let s = SleepStreak.build(nights: [night(ending: 18, hours: 7.5 - 4.0 / 60)], goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(s.current, 1)
        let t = SleepStreak.build(nights: [night(ending: 18, hours: 7.5 - 10.0 / 60)], goal: goal, today: date(18, 10), calendar: utc)
        XCTAssertEqual(t.current, 0)
    }

    func testTheLongestNightOfADayCounts() {
        let nap = SleepNight(start: date(18, 13), end: date(18, 14), epochs: [])
        let s = SleepStreak.build(nights: [nap, night(ending: 18, hours: 8)], goal: goal, today: date(18, 15), calendar: utc)
        XCTAssertEqual(s.current, 1)
        XCTAssertEqual(s.week.last?.inBed, 8 * 3600)
    }
}

final class NoctisSeasonTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func day(_ y: Int, _ m: Int, _ d: Int) -> Date {
        utc.date(from: DateComponents(year: y, month: m, day: d, hour: 12))!
    }

    func testTheYear() {
        XCTAssertEqual(NoctisSeason.at(day(2026, 12, 18), calendar: utc), .christmas)
        XCTAssertEqual(NoctisSeason.at(day(2026, 12, 31), calendar: utc), .newYear)
        XCTAssertEqual(NoctisSeason.at(day(2027, 1, 2), calendar: utc), .newYear)
        XCTAssertEqual(NoctisSeason.at(day(2027, 1, 3), calendar: utc), .none)
        XCTAssertEqual(NoctisSeason.at(day(2027, 2, 14), calendar: utc), .valentine)
        XCTAssertEqual(NoctisSeason.at(day(2027, 10, 31), calendar: utc), .halloween)
        XCTAssertEqual(NoctisSeason.at(day(2027, 7, 20), calendar: utc), .summer)
    }

    func testEaster() {
        let easter = NoctisSeason.easter(2027, calendar: utc)!
        XCTAssertEqual(utc.dateComponents([.month, .day], from: easter), DateComponents(month: 3, day: 28))
        XCTAssertEqual(NoctisSeason.at(day(2027, 3, 25), calendar: utc), .easter)
        XCTAssertEqual(NoctisSeason.at(day(2027, 3, 29), calendar: utc), .easter)
        XCTAssertEqual(NoctisSeason.at(day(2027, 3, 31), calendar: utc), .none)
    }
}
