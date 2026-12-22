import XCTest
@testable import NoctisCore

final class WidgetBoardTests: XCTestCase {
    private var calendar: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Europe/Nicosia")!
        return c
    }()

    /// 16 Dec 2026, 10:30 PM in Limassol.
    private var evening: Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 22, minute: 30))! }

    private func inputs(alarms: [DeviceAlarm]? = [DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5, 6, 7], window: 30, on: true)],
                        tracking: Bool = false, linked: Bool = true, reach: Reach = .online) -> WidgetPlanner.Inputs {
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "h:mm a"
        let clock = DateFormatter()
        clock.timeZone = calendar.timeZone
        clock.locale = Locale(identifier: "en_US_POSIX")
        clock.dateFormat = "h:mm"
        return WidgetPlanner.Inputs(
            linked: linked, reach: reach, boardOffline: false, bedside: true, isTracking: tracking,
            trackingStarted: tracking ? evening.addingTimeInterval(-25 * 60) : nil, alarms: alarms, latestNight: nil,
            weather: CurrentWeather(place: "Limassol", condition: .clear, temperature: 14),
            firstEvent: { _ in "Lecture 8:30 AM" }, time: { formatter.string(from: $0) }, clock: { clock.string(from: $0) })
    }

    func testTheEveningSaysTheAlarmAndWindsDownBeforeBed() {
        let moments = WidgetPlanner.moments(from: evening, horizon: 3600, inputs: inputs(), calendar: calendar)
        XCTAssertEqual(moments.count, 5)
        let first = moments[0]
        XCTAssertEqual(first.numerals, "6:45")
        XCTAssertEqual(first.caption, "Next alarm · Tomorrow")
        XCTAssertEqual(first.strong, "Time to wind down.")
        XCTAssertEqual(first.action, .startSleep)
        XCTAssertEqual(first.mood, .open)   // more than eight hours left: not sleepy yet
        XCTAssertTrue(first.countsDown)
        XCTAssertEqual(first.rows.first?.value, "Lecture 8:30 AM")
        // At 10:45 PM bedtime has come; 15 minutes later it has passed.
        XCTAssertEqual(moments[2].strong, "Past bedtime.")
        XCTAssertEqual(moments[2].mood, .sleepy)
    }

    func testATrackedNightTurnsIntoTheMorningWhenTheAlarmRings() {
        let moments = WidgetPlanner.moments(from: evening, horizon: 12 * 3600, inputs: inputs(tracking: true), calendar: calendar)
        XCTAssertEqual(moments[0].strong, "Sleep well.")
        XCTAssertEqual(moments[0].mood, .closed)
        XCTAssertFalse(moments[0].countsDown)
        XCTAssertTrue(moments[0].caption.hasPrefix("Tracking since"))
        let morning = moments.first { $0.at > self.evening.addingTimeInterval(8.5 * 3600) }!
        XCTAssertNotEqual(morning.strong, "Sleep well.")
        XCTAssertNotEqual(morning.mood, .closed)
    }

    func testUnlinkedSaysSoAndLinks() {
        let m = WidgetPlanner.moments(from: evening, horizon: 0, inputs: inputs(alarms: nil, linked: false, reach: .unlinked), calendar: calendar)[0]
        XCTAssertFalse(m.caption.contains("linked"), "the card says it; the line above the numbers is the date")
        XCTAssertTrue(m.caption.contains(","), m.caption)
        XCTAssertEqual(m.action, .device)
        XCTAssertEqual(m.mood, .sad)
    }

    func testMomentLookupNeverShowsOldWords() {
        let moments = WidgetPlanner.moments(from: evening, horizon: 3600, inputs: inputs(), calendar: calendar)
        let board = WidgetBoard(savedAt: evening, linked: true, moments: moments)
        XCTAssertNil(board.moment(at: evening.addingTimeInterval(-1)))
        XCTAssertEqual(board.moment(at: evening.addingTimeInterval(20 * 60))?.at, evening.addingTimeInterval(15 * 60))
        XCTAssertNotNil(board.moment(at: evening.addingTimeInterval(3600 + 14 * 60)))
        XCTAssertNil(board.moment(at: evening.addingTimeInterval(3600 + 16 * 60)))
        XCTAssertEqual(board.timelineDates(from: evening.addingTimeInterval(60), until: evening.addingTimeInterval(1800)).count, 3)
    }

    func testTheBoardSurvivesTheTripThroughTheAppGroup() {
        let night = WidgetNight(start: evening, end: evening.addingTimeInterval(7 * 3600), rest: 7 * 3600 + 240,
                                weekAverage: 6.5 * 3600, levels: [0.2, 0.8, 0.5])
        let board = WidgetBoard(savedAt: evening, linked: true, alarmAt: evening.addingTimeInterval(8 * 3600),
                                weather: WidgetWeather(place: "Limassol", condition: .rain, temperature: 14),
                                latitude: 34.7, longitude: 33.0, lastNight: night,
                                moments: WidgetPlanner.moments(from: evening, horizon: 1800, inputs: inputs(), calendar: calendar))
        XCTAssertEqual(WidgetBoard.decode(board.encoded()), board)
        XCTAssertNil(WidgetBoard.decode(Data("nope".utf8)))
        XCTAssertEqual(night.comparison, "Longer than your week.")
        XCTAssertEqual(night.mood, .happy)
    }

    func testBarsAverageTheNight() {
        XCTAssertEqual(WidgetNight.bars([0, 1, 0, 1], count: 2), [0.5, 0.5])
        XCTAssertEqual(WidgetNight.bars([0.3], count: 10), [0.3])
        XCTAssertEqual(WidgetNight.bars(Array(repeating: 2, count: 100), count: 32).count, 32)
        XCTAssertEqual(WidgetNight.bars([], count: 5), [])
    }

    func testTheNightBecomesARidge() {
        let stages: [SleepStage?] = Array(repeating: .awake, count: 40) + Array(repeating: .deep, count: 40) + Array(repeating: nil, count: 16)
        let ridge = WidgetNight.ridge(stages)
        XCTAssertEqual(ridge.count, 48)
        XCTAssertEqual(ridge[5], 0, accuracy: 1e-9)
        XCTAssertEqual(ridge[30], 1, accuracy: 1e-9)
        XCTAssertEqual(ridge[47], 0, accuracy: 1e-9)
        XCTAssertTrue(WidgetNight.ridge([]).isEmpty)
    }

    func testLinksRoundTrip() {
        for link in WidgetLink.allCases { XCTAssertEqual(WidgetLink(url: link.url), link) }
        XCTAssertNil(WidgetLink(url: URL(string: "https://offhours.tech/start-sleep")!))
        XCTAssertEqual(WidgetArt.fileName(.medium, .happy), "noctis-medium-happy.png")
    }

    func testSunLine() {
        let rise = evening.addingTimeInterval(-15 * 3600), set = evening.addingTimeInterval(-5 * 3600)
        let w = WidgetWeather(place: "Limassol", condition: .clear, temperature: 14, sunrise: rise, sunset: set,
                              nextSunrise: evening.addingTimeInterval(9 * 3600))
        XCTAssertEqual(w.sunLine(at: evening.addingTimeInterval(-8 * 3600), time: { _ in "X" }), "Sunset X")
        XCTAssertEqual(w.sunLine(at: evening, time: { _ in "Y" }), "Sunrise Y")
    }
}
