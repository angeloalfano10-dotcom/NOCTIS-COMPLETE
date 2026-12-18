import Foundation
import XCTest
@testable import NoctisCore

final class SleepScheduleTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testUsualTimesAcrossMidnight() {
        let nights = [
            SleepNightFixtures.quietNight(start: date(14, 23, 30), quietHours: 7.5),
            SleepNightFixtures.quietNight(start: date(16, 0, 30), quietHours: 7),
            SleepNightFixtures.quietNight(start: date(16, 23, 0), quietHours: 8),
        ]
        let s = SleepSchedule.build(nights: nights, calendar: utc)
        XCTAssertEqual(s.nights.count, 3)
        XCTAssertEqual(s.usualBed, DateComponents(hour: 23, minute: 40))
        XCTAssertEqual(s.usualUp, DateComponents(hour: 7, minute: 10))
        XCTAssertNotNil(s.steadiness)
    }

    func testTooFewNightsHaveNoUsual() {
        let s = SleepSchedule.build(nights: [SleepNightFixtures.quietNight(start: date(16, 23), quietHours: 7)], calendar: utc)
        XCTAssertNil(s.usualBed)
        XCTAssertNil(s.steadiness)
    }

    func testAlarmIdeasPutTheGoalFirst() {
        let ideas = AlarmIdea.ideas(bedtime: date(17, 23, 0), settle: 15 * 60, goal: 7.5 * 3600, calendar: utc) { d in
            let c = Calendar(identifier: .gregorian)
            var u = c; u.timeZone = TimeZone(identifier: "UTC")!
            let x = u.dateComponents([.hour, .minute], from: d)
            return String(format: "%02d:%02d", x.hour!, x.minute!)
        }
        XCTAssertEqual(ideas.first?.title, "06:30")
        XCTAssertTrue(ideas.first!.best)
        // 23:15 asleep + 6 cycles = 08:15, + 5 cycles = 06:45 (too close to the goal), + 4 = 05:15.
        XCTAssertEqual(ideas.dropFirst().map(\.title), ["05:15", "08:15"])
    }
}
