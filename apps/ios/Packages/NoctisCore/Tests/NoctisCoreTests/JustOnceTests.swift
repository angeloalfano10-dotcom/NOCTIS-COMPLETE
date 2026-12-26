import XCTest
@testable import NoctisCore

final class JustOnceTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    /// 22:00 on Thursday 24 December 2026.
    private var evening: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 22))! }
    private let weekdays = DeviceAlarm(id: "a", hour: 7, minute: 0, days: [1, 2, 3, 4, 5], zone: "UTC", tone: 1)

    func testLaterGoesInOneSaveAndLeavesTheWeekAlone() throws {
        let change = try XCTUnwrap(weekdays.justOnce(hour: 8, minute: 30, among: [weekdays], after: evening, calendar: calendar))
        XCTAssertEqual(change.skipped.omit, "20261225")
        XCTAssertEqual(change.skipped.hour, 7)
        XCTAssertEqual(change.skipped.days, [1, 2, 3, 4, 5])
        XCTAssertEqual(change.extra.date, "20261225")
        XCTAssertEqual(change.extra.days, [])
        XCTAssertEqual(change.extra.tone, 1)
        XCTAssertNotEqual(change.extra.id, weekdays.id)
        XCTAssertTrue(change.oneSave)
    }

    func testEarlierNeedsTheSkipFirst() {
        XCTAssertEqual(weekdays.justOnce(hour: 6, minute: 0, among: [weekdays], after: evening, calendar: calendar)?.oneSave, false)
    }

    func testNotOfferedWhenNOCTISCouldNotKeepIt() {
        let first = DeviceAlarm(id: "b", hour: 5, minute: 0, days: [1, 2, 3, 4, 5, 6, 7], zone: "UTC")
        XCTAssertNil(weekdays.justOnce(hour: 8, minute: 0, among: [weekdays, first], after: evening, calendar: calendar))
        var skipped = weekdays
        skipped.omit = "20261225"
        XCTAssertNil(skipped.justOnce(hour: 8, minute: 0, among: [skipped], after: evening, calendar: calendar))
        let full = [weekdays] + (1..<DeviceAlarm.limit).map { DeviceAlarm(id: "x\($0)", on: false) }
        XCTAssertNil(weekdays.justOnce(hour: 8, minute: 0, among: full, after: evening, calendar: calendar))
        let once = DeviceAlarm(id: "o", days: [], zone: "UTC")
        XCTAssertNil(once.justOnce(hour: 8, minute: 0, among: [once], after: evening, calendar: calendar))
    }

    func testDaysInWords() {
        XCTAssertEqual(weekdays.everyText, "weekday")
        XCTAssertEqual(DeviceAlarm(days: [1, 3]).everyText, "Mon, Wed")
        XCTAssertEqual(StageWords.until(58 * 3600), "in 2 days")
        XCTAssertEqual(StageWords.until(25 * 3600), "in 1 day")
    }
}
