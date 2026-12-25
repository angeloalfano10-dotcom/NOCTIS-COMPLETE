import XCTest
@testable import NoctisCore

final class TonightReadinessTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    /// 22:00 on 24 December 2026.
    private var evening: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 24, hour: 22))! }

    private func build(now: Date? = nil, linked: Bool = true, reach: Reach = .online, boardOffline: Bool = false,
                       isTracking: Bool = false, ringIn: TimeInterval? = 9 * 3600, confirmedAgo: TimeInterval? = 60,
                       unsent: Bool = false) -> TonightReadiness? {
        let now = now ?? evening
        return TonightReadiness.build(now: now, linked: linked, reach: reach, boardOffline: boardOffline, isTracking: isTracking,
                                      nextRing: ringIn.map { now.addingTimeInterval($0) },
                                      confirmedAt: confirmedAgo.map { now.addingTimeInterval(-$0) }, unsentChanges: unsent,
                                      calendar: calendar)
    }

    func testReadyWhenConfirmedAndReachable() {
        XCTAssertEqual(build()?.ready, true)
        XCTAssertEqual(build()?.rows.count, 2)
    }

    func testNotReadyWhileTheChangeIsOnlyOnThePhone() {
        XCTAssertEqual(build(unsent: true)?.ready, false)
        XCTAssertEqual(build(confirmedAgo: nil)?.ready, false)
    }

    func testNotReadyWhenOfflineOrNotHeardLately() {
        XCTAssertEqual(build(reach: .offline)?.ready, false)
        XCTAssertEqual(build(boardOffline: true)?.ready, false)
        XCTAssertEqual(build(reach: .checking)?.ready, false)
        XCTAssertEqual(build(confirmedAgo: 31 * 60)?.ready, false)
    }

    func testOnlyShownInTheEveningBeforeAnAlarm() {
        XCTAssertNil(build(now: evening.addingTimeInterval(-10 * 3600)))
        XCTAssertNil(build(ringIn: nil))
        XCTAssertNil(build(ringIn: 20 * 3600))
        XCTAssertNil(build(linked: false))
        XCTAssertNil(build(isTracking: true))
    }
}
