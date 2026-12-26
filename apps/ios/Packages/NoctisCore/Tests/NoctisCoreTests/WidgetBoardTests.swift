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
        XCTAssertEqual(ridge[5], WidgetNight.awakeHeight, accuracy: 1e-9)
        XCTAssertEqual(ridge[30], 1, accuracy: 1e-9)
        XCTAssertEqual(ridge[47], 0, accuracy: 1e-9, "what was not recorded is not being awake")
        XCTAssertTrue(WidgetNight.ridge([]).isEmpty)
    }

    // MARK: The alarm a widget shows

    private func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func board(alarms: [DeviceAlarm]) -> WidgetBoard {
        WidgetBoard(savedAt: evening, linked: true, alarmAt: DeviceAlarm.nextRing(alarms, after: evening, calendar: calendar)?.at,
                    moments: WidgetPlanner.moments(from: evening, inputs: inputs(alarms: alarms), calendar: calendar))
    }

    func testARepeatingAlarmIsStillThereAfterItRang() {
        let alarm = DeviceAlarm(id: "a1", hour: 6, minute: 50, days: [1, 2, 3, 4, 5, 6, 7], on: true)
        let board = board(alarms: [alarm])
        XCTAssertEqual(board.moments[0].alarmAt, at(17, 6, 50))
        XCTAssertEqual(WidgetBoard.decode(board.encoded())?.moments[0].alarmAt, at(17, 6, 50))
        let snapshot = NextAlarmSnapshot(linked: true, nextRingAt: at(17, 6, 50), confirmedAt: evening)
        func next(_ date: Date) -> WidgetAlarm { .next(after: date, snapshot: snapshot, board: board) }
        XCTAssertEqual(next(at(17, 6, 49)), .at(at(17, 6, 50), trusted: true))
        XCTAssertEqual(next(at(17, 6, 51)), .at(at(18, 6, 50), trusted: true), "between two moments")
        XCTAssertEqual(next(at(17, 20)), .at(at(18, 6, 50), trusted: true))
        XCTAssertEqual(next(at(17, 23)), .unknown, "a day after NOCTIS last said something")
    }

    func testARepeatingAlarmStaysAsOldNewsAfterADayWithoutTheApp() {
        var alarm = DeviceAlarm(id: "a1", hour: 6, minute: 50, days: [1, 2, 3, 4, 5, 6, 7], on: true)
        alarm.zone = "Europe/Nicosia"
        var board = board(alarms: [alarm])
        board.alarms = [alarm]
        let snapshot = NextAlarmSnapshot(linked: true, nextRingAt: at(17, 6, 50), confirmedAt: evening)
        XCTAssertEqual(WidgetAlarm.next(after: at(19, 12), snapshot: snapshot, board: board), .at(at(20, 6, 50), trusted: false))
        // A board older than NOCTIS's last word may hold an alarm that has gone since.
        let newer = NextAlarmSnapshot(linked: true, nextRingAt: at(17, 6, 50), confirmedAt: evening.addingTimeInterval(60))
        XCTAssertEqual(WidgetAlarm.next(after: at(19, 12), snapshot: newer, board: board), .unknown)
    }

    func testAPlanBeforeTheNextAlarmSaysThereIsNone() {
        // 16 Dec 2026 is a Wednesday: an alarm for Mondays only leaves tomorrow without one.
        let monday = [DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1], on: true)]
        let m = WidgetPlanner.moments(from: evening, horizon: 0, inputs: inputs(alarms: monday), calendar: calendar)[0]
        XCTAssertEqual(m.gap, "No alarm tomorrow")
        XCTAssertEqual(m.action, .wakeTime)
        XCTAssertNil(WidgetPlanner.moments(from: evening, horizon: 0, inputs: inputs(), calendar: calendar)[0].gap)
    }

    func testAForecastTheWidgetFetchedStandsInForAnOldOne() {
        let old = WidgetWeather(place: "Limassol", condition: .clear, temperature: 14)
        let new = WidgetWeather(place: "Limassol", condition: .rain, temperature: 11)
        let board = WidgetBoard(savedAt: evening, linked: true, weather: old, latitude: 34.7, longitude: 33.0)
        let later = evening.addingTimeInterval(5 * 3600)
        let fetched = WidgetForecast(fetchedAt: later, latitude: 34.7, longitude: 33.0, weather: new)
        XCTAssertNil(board.freshWeather(at: later, fetched: nil))
        XCTAssertEqual(board.freshWeather(at: later, fetched: fetched), new)
        var moved = board
        moved.latitude = 51.5
        XCTAssertNil(moved.freshWeather(at: later, fetched: fetched), "another place's weather")
    }

    func testSiriOnlyCallsAnAlarmSetWhenNoctisJustAnswered() {
        func words(linked: Bool = true, answering: Bool, next: Date?) -> String {
            NextAlarmAnswer.words(linked: linked, answering: answering, next: next, now: evening, calendar: calendar,
                                  time: { _ in "6:45" })
        }
        XCTAssertEqual(words(answering: true, next: at(17, 6, 45)), "Your next NOCTIS alarm is tomorrow at 6:45.")
        XCTAssertEqual(words(answering: true, next: nil), "NOCTIS has no alarm set.")
        XCTAssertTrue(words(answering: false, next: at(17, 6, 45)).hasPrefix("NOCTIS isn’t answering"))
        XCTAssertEqual(words(linked: false, answering: false, next: nil), ShortcutFailure.notLinked.message)
    }

    func testAnAlarmThatRingsOnceIsGoneAfterIt() {
        let board = board(alarms: [DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [], on: true)])
        let snapshot = NextAlarmSnapshot(linked: true, nextRingAt: at(17, 6, 45), confirmedAt: evening)
        XCTAssertEqual(WidgetAlarm.next(after: at(17, 7), snapshot: snapshot, board: board), .off)
    }

    func testAWidgetNeverCallsWhatItDoesNotKnowNoAlarm() {
        let ring = at(17, 6, 45), after = at(17, 7)
        func next(_ snapshot: NextAlarmSnapshot, _ date: Date, _ board: WidgetBoard? = nil) -> WidgetAlarm {
            .next(after: date, snapshot: snapshot, board: board)
        }
        XCTAssertEqual(next(.init(linked: true, nextRingAt: ring, confirmedAt: evening), after), .unknown, "no board to ask")
        XCTAssertEqual(next(.init(linked: true, nextRingAt: ring, confirmedAt: evening, offlineAtLastCheck: true), evening),
                       .at(ring, trusted: false))
        XCTAssertEqual(next(.init(linked: true, confirmedAt: evening), evening), .off)
        XCTAssertEqual(next(.init(linked: true, confirmedAt: evening, offlineAtLastCheck: true), evening), .unknown)
        XCTAssertEqual(next(.init(linked: true), evening), .unknown)
        // A board an older version of the app wrote has no alarm times in its moments.
        var old = board(alarms: [DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5, 6, 7], on: true)])
        for i in old.moments.indices { old.moments[i].alarmAt = nil }
        XCTAssertEqual(next(.init(linked: true, nextRingAt: ring, confirmedAt: evening), after, old), .unknown)
    }

    func testTheWordsStayTheAppsOwnLongAfterTheLastCheck() {
        let snapshot = NextAlarmSnapshot(linked: true, nextRingAt: at(17, 6, 45), confirmedAt: evening)
        XCTAssertTrue(WidgetAlarm.holds(snapshot, at: evening.addingTimeInterval(8 * 3600)))
        XCTAssertFalse(WidgetAlarm.holds(snapshot, at: evening.addingTimeInterval(25 * 3600)))
    }

    func testOldWeatherIsNotTheWeatherNow() {
        let board = WidgetBoard(savedAt: evening, linked: true, weather: WidgetWeather(place: "Limassol", condition: .clear, temperature: 14))
        XCTAssertNotNil(board.freshWeather(at: evening.addingTimeInterval(2 * 3600)))
        XCTAssertNil(board.freshWeather(at: evening.addingTimeInterval(4 * 3600)))
    }

    func testAfterMidnightTheFirstPlanIsTodays() {
        let moments = WidgetPlanner.moments(from: at(16, 23), horizon: 2 * 3600, inputs: inputs(), calendar: calendar)
        XCTAssertEqual(moments.first?.rows.first?.label, "Tomorrow")
        XCTAssertEqual(moments.last?.rows.first?.label, "Today")
    }

    func testLinksRoundTrip() {
        for link in WidgetLink.allCases { XCTAssertEqual(WidgetLink(url: link.url), link) }
        XCTAssertNil(WidgetLink(url: URL(string: "https://offhours.tech/start-sleep")!))
        XCTAssertEqual(WidgetScene.hour(.medium, 7), "lake-medium-7.jpg")
    }

    func testSunLine() {
        let rise = evening.addingTimeInterval(-15 * 3600), set = evening.addingTimeInterval(-5 * 3600)
        let w = WidgetWeather(place: "Limassol", condition: .clear, temperature: 14, sunrise: rise, sunset: set,
                              nextSunrise: evening.addingTimeInterval(9 * 3600))
        XCTAssertEqual(w.sunLine(at: evening.addingTimeInterval(-8 * 3600), time: { _ in "X" }), "Sunset X")
        XCTAssertEqual(w.sunLine(at: evening, time: { _ in "Y" }), "Sunrise Y")
    }
}
