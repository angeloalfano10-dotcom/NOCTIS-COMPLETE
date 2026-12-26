import XCTest
@testable import NoctisCore

@MainActor
private final class FakeListener: SleepListening {
    var access: MicrophoneAccess = .allowed
    var grants = true
    var fails = false
    var level: (@MainActor (Double) -> Void)?
    var sound: (@MainActor (SleepSound) -> Void)?
    var starts = 0
    var stops = 0

    func requestAccess() async -> Bool {
        access = grants ? .allowed : .refused
        return grants
    }

    func start(level: @escaping @MainActor (Double) -> Void, sound: @escaping @MainActor (SleepSound) -> Void) throws {
        if fails { throw CocoaError(.featureUnsupported) }
        self.level = level
        self.sound = sound
        starts += 1
    }

    func stop() {
        stops += 1
        level = nil
        sound = nil
    }
}

/// NOCTIS as the night sees it: the alarms it has, and the times it was told to wake its owner.
@MainActor
private final class FakeDevice: NoctisWaking {
    var alarms: [DeviceAlarm]?
    var takes = true
    var woken: [String] = []

    init(alarms: [DeviceAlarm]?) { self.alarms = alarms }

    func wakeNow(alarm: DeviceAlarm) async -> Bool {
        woken.append(alarm.id)
        return takes
    }
}

/// A clock the test moves by hand.
@MainActor
private final class Clock {
    var now: Date
    init(_ now: Date) { self.now = now }
}

final class SleepSessionTests: XCTestCase {
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    /// Every day at 7:00 with a half-hour window.
    private let seven = DeviceAlarm(id: "a1", hour: 7, minute: 0, days: [1, 2, 3, 4, 5, 6, 7], window: 30)

    @MainActor
    private func make(alarms: [DeviceAlarm]?, at start: Date, store: MemorySleepStore = MemorySleepStore())
        -> (SleepSession, FakeListener, FakeDevice, Clock) {
        let clock = Clock(start)
        let listener = FakeListener()
        let device = FakeDevice(alarms: alarms)
        let session = SleepSession(book: SleepBook(store: store), listener: listener, noctis: device,
                                   now: { clock.now }, calendar: utc)
        return (session, listener, device, clock)
    }

    /// Feeds ten readings a second for a number of seconds: a quiet room, with a rustle every ten seconds when `stirring`.
    @MainActor
    private func feed(_ listener: FakeListener, _ clock: Clock, seconds: Int, stirring: Bool = false) {
        for tenth in 0..<(seconds * 10) {
            clock.now = clock.now.addingTimeInterval(0.1)
            var db = -62.0
            if stirring, tenth % 100 < 8 { db = -40 }
            listener.level?(db)
        }
    }

    /// Lets the little tasks the session starts run.
    @MainActor
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    @MainActor
    func testNoctisIsToldOnceAtALightMomentInsideTheWindow() async {
        let (session, listener, device, clock) = make(alarms: [seven], at: date(12, 23))
        await session.start()
        XCTAssertEqual(session.state, .tracking)
        XCTAssertEqual(session.nextAlarm?.at, date(13, 7))

        // Stirring before the window says nothing to NOCTIS.
        clock.now = date(13, 6, 10)
        feed(listener, clock, seconds: 70, stirring: true)
        await settle()
        XCTAssertTrue(device.woken.isEmpty)

        // Quiet inside the window: still nothing.
        clock.now = date(13, 6, 35)
        feed(listener, clock, seconds: 70)
        await settle()
        XCTAssertTrue(device.woken.isEmpty)

        // Stirring inside the window: NOCTIS is told, once.
        feed(listener, clock, seconds: 120, stirring: true)
        await settle()
        XCTAssertEqual(device.woken, ["a1"])
        XCTAssertNotNil(session.lightWake)
        XCTAssertEqual(session.state, .tracking, "the phone never rings: the night goes on until you're up")

        session.wakeUp()
        XCTAssertEqual(session.state, .morning)
        XCTAssertEqual(session.finished?.lightWake, session.lightWake)
        XCTAssertEqual(session.book.nights.count, 1, "the night is kept")
        session.closeMorning()
        XCTAssertEqual(session.state, .idle)
    }

    @MainActor
    func testANoctisThatDidntTakeItIsToldAgainAtTheNextLightMoment() async {
        let (session, listener, device, clock) = make(alarms: [seven], at: date(12, 23))
        device.takes = false
        await session.start()
        clock.now = date(13, 6, 35)
        feed(listener, clock, seconds: 40, stirring: true)
        await settle()
        XCTAssertEqual(device.woken.count, 1)
        XCTAssertNil(session.lightWake)
        feed(listener, clock, seconds: 90, stirring: true)
        await settle()
        XCTAssertGreaterThanOrEqual(device.woken.count, 2, "tried again, a minute or more later")
    }

    @MainActor
    func testWithoutAWindowOrWithoutAlarmsItOnlyListens() async {
        var exact = seven
        exact.window = 0
        for alarms in [[exact], nil, []] as [[DeviceAlarm]?] {
            let (session, listener, device, clock) = make(alarms: alarms, at: date(12, 23))
            await session.start()
            clock.now = date(13, 6, 45)
            feed(listener, clock, seconds: 90, stirring: true)
            session.tick()
            await settle()
            XCTAssertTrue(device.woken.isEmpty)
            XCTAssertEqual(session.state, .tracking)
        }
    }

    @MainActor
    func testAnAlarmThatIsOffIsLeftAlone() async {
        var off = seven
        off.on = false
        let (session, _, _, _) = make(alarms: [off], at: date(12, 23))
        XCTAssertNil(session.nextAlarm)
    }

    @MainActor
    func testAMicrophoneThatIsOffIsSaidPlainlyAndNothingStarts() async {
        let (session, listener, _, _) = make(alarms: [seven], at: date(12, 23))
        listener.access = .notAsked
        listener.grants = false
        await session.start()
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(session.problem, .microphoneOff)

        listener.access = .allowed
        listener.fails = true
        await session.start()
        XCTAssertEqual(session.state, .idle)
        XCTAssertEqual(session.problem, .couldNotListen)
        XCTAssertNil(session.started)
    }

    @MainActor
    func testAShortTryIsNotKept() async {
        let (session, listener, _, clock) = make(alarms: nil, at: date(12, 23))
        await session.start()
        feed(listener, clock, seconds: 120)
        session.wakeUp()
        XCTAssertEqual(session.state, .morning)
        XCTAssertTrue(session.finishedTooShort)
        XCTAssertTrue(session.book.nights.isEmpty)
        XCTAssertGreaterThan(listener.stops, 0)
    }

    @MainActor
    func testAForgottenNightEndsByItself() async {
        let (session, listener, _, clock) = make(alarms: nil, at: date(12, 23))
        await session.start()
        feed(listener, clock, seconds: 60)
        clock.now = date(13, 15, 1)
        session.tick()
        XCTAssertEqual(session.state, .morning)
    }

    @MainActor
    func testANightInterruptedByTheAppClosingIsKeptNextTime() async {
        let store = MemorySleepStore()
        do {
            let (session, listener, _, clock) = make(alarms: nil, at: date(12, 23), store: store)
            await session.start()
            feed(listener, clock, seconds: 20 * 60)     // twenty minutes, saved as it goes
            XCTAssertEqual(session.state, .tracking)
        }
        XCTAssertNotNil(store.loadCurrent())
        let book = SleepBook(store: store)
        let again = SleepSession(book: book, listener: FakeListener(), noctis: nil)
        XCTAssertEqual(again.state, .idle)
        XCTAssertEqual(book.nights.count, 1, "the interrupted night is kept")
        XCTAssertNil(store.loadCurrent())
        XCTAssertGreaterThanOrEqual(book.nights[0].inBed, 15 * 60)
    }

    @MainActor
    func testErasingStopsEverythingAndForgetsTheNights() async {
        let store = MemorySleepStore(nights: [SampleSleep.night(endingOn: date(12, 0), calendar: utc, sample: false)])
        let (session, listener, _, _) = make(alarms: nil, at: date(12, 23), store: store)
        await session.start()
        session.eraseAll()
        XCTAssertEqual(session.state, .idle)
        XCTAssertTrue(session.book.nights.isEmpty)
        XCTAssertTrue(store.loadNights().isEmpty)
        XCTAssertGreaterThan(listener.stops, 0)
    }
}

/// A night that ran on NOCTIS and whose report did not come.
final class LeftNightTests: XCTestCase {
    @MainActor
    func testANightLeftWithoutItsReportStaysLeftUntilSomeoneAsks() async throws {
        let h = try await Harness(linked: true)
        h.noctis.nightStart = Date(timeIntervalSince1970: 1_800_000_000)
        await h.start()
        let remote = try XCTUnwrap(h.model.remote)
        XCTAssertEqual(remote.night, h.noctis.nightStart)
        let session = SleepSession(book: SleepBook(store: MemorySleepStore()), noctis: h.model)

        h.noctis.online = false
        session.receiveBoardNight(remote)
        await h.until("the report to fail") { session.syncError != nil && !session.syncing }
        XCTAssertFalse(session.canGetLeftReport(remote), "it has not been left yet")
        session.leaveReport()
        XCTAssertEqual(session.state, .idle)

        // The next word from NOCTIS brings the same night again: it stays left.
        session.receiveBoardNight(remote)
        XCTAssertEqual(session.state, .idle)
        XCTAssertNil(session.syncError)
        XCTAssertTrue(session.canGetLeftReport(remote))

        h.noctis.online = true
        session.receiveBoardNight(remote, asked: true)
        await h.until("the report") { session.state == .morning }
        XCTAssertEqual(session.book.nights.count, 1)
        session.closeMorning()
        XCTAssertFalse(session.canGetLeftReport(remote), "it came home")
    }
}

final class DeviceAlarmTests: XCTestCase {
    private var utc: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }()

    /// 12 December 2026 is a Saturday.
    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testWeekdayAlarmsSkipTheWeekend() {
        let a = DeviceAlarm(id: "w", hour: 6, minute: 30, days: [1, 2, 3, 4, 5])
        XCTAssertEqual(a.next(after: date(12, 22), calendar: utc), date(14, 6, 30), "Saturday night rings Monday")
        XCTAssertEqual(a.next(after: date(14, 6, 29), calendar: utc), date(14, 6, 30))
        XCTAssertEqual(a.next(after: date(14, 6, 30), calendar: utc), date(15, 6, 30), "exactly at the time is past")
        XCTAssertEqual(DeviceAlarm(id: "s", hour: 9, minute: 0, days: [6, 7]).next(after: date(12, 22), calendar: utc), date(13, 9))
        XCTAssertEqual(DeviceAlarm(id: "o", hour: 9, minute: 0, days: []).next(after: date(12, 22), calendar: utc), date(13, 9))
    }

    func testTheNextOfSeveral() {
        let list = [DeviceAlarm(id: "late", hour: 9, minute: 0, days: [6, 7]),
                    DeviceAlarm(id: "early", hour: 7, minute: 15, days: [7]),
                    DeviceAlarm(id: "off", hour: 5, minute: 0, days: [], on: false)]
        let next = DeviceAlarm.nextRing(list, after: date(12, 23), calendar: utc)
        XCTAssertEqual(next?.alarm.id, "early")
        XCTAssertEqual(next?.at, date(13, 7, 15))
    }

    func testOnTheWire() {
        let a = DeviceAlarm(id: "a1", hour: 6, minute: 5, days: [5, 1, 1, 9], window: 20)
        XCTAssertEqual(a.days, [1, 5], "days are tidied")
        XCTAssertEqual(a.json["time"].string, "06:05")
        XCTAssertEqual(DeviceAlarm(json: a.json), a)
        XCTAssertNil(DeviceAlarm(json: ["id": "x", "time": "25:00"]))
        XCTAssertNil(DeviceAlarm(json: ["time": "06:00"]), "an alarm needs its id")
        XCTAssertEqual(a.daysText, "Mon, Fri")
        XCTAssertEqual(DeviceAlarm(days: [1, 2, 3, 4, 5]).daysText, "Weekdays")
        XCTAssertEqual(DeviceAlarm(days: []).daysText, "Once")
    }

    func testNoAlarmsInTheStateMeansNoctisCantTakeThem() {
        XCTAssertNil(RemoteState(json: ["board": "NOCTIS"]).alarms)
        XCTAssertEqual(RemoteState(json: ["alarms": []]).alarms, [])
    }

    func testALightMomentIsStirringInTheLastMinute() {
        let alarm = date(13, 7)
        let still = [SleepEpoch(start: date(13, 6, 40)), SleepEpoch(start: date(13, 6, 40).addingTimeInterval(30))]
        let stirring = [SleepEpoch(start: date(13, 6, 40), movements: 1),
                        SleepEpoch(start: date(13, 6, 40).addingTimeInterval(30), movements: 2)]
        let now = date(13, 6, 41)
        XCTAssertFalse(SmartWake.shouldWake(now: date(13, 6, 20), alarm: alarm, window: 30, recent: stirring), "before the window")
        XCTAssertFalse(SmartWake.shouldWake(now: now, alarm: alarm, window: 30, recent: still))
        XCTAssertTrue(SmartWake.shouldWake(now: now, alarm: alarm, window: 30, recent: stirring))
        XCTAssertFalse(SmartWake.shouldWake(now: now, alarm: alarm, window: 0, recent: stirring), "no window")
        XCTAssertFalse(SmartWake.shouldWake(now: alarm, alarm: alarm, window: 30, recent: stirring), "at the time NOCTIS rings itself")
        XCTAssertFalse(SmartWake.shouldWake(now: date(13, 6, 55), alarm: alarm, window: 30, recent: stirring), "old slices")
    }

    func testAlarmsGoToNoctisAndComeBack() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        let list = [DeviceAlarm(id: "a1", hour: 6, minute: 30), DeviceAlarm(id: "a2", hour: 9, minute: 0, days: [6, 7], window: 0)]
        let state = try await bridge.alarms(list)
        XCTAssertEqual(state.alarms, list)
        XCTAssertEqual(noctis.alarms, list)
        try await bridge.wake(alarm: "a1")
        XCTAssertEqual(noctis.wakes, ["a1"])
    }

    func testTodaysNoctisSaysItCantAndTheAppSaysSo() async throws {
        let (bridge, _, noctis, _) = try await linkedPair()
        noctis.takesAlarms = false
        let state = try await bridge.hello(who: nil)
        XCTAssertNil(state.alarms)
        do {
            _ = try await bridge.alarms([DeviceAlarm()])
            XCTFail("an old NOCTIS doesn't know the request")
        } catch let e as BridgeError {
            if case .refused = e {} else { XCTFail("\(e)") }
        }
    }
}

/// A night ended or fetched without the night screen.
final class NightWithoutItsScreenTests: XCTestCase {
    @MainActor
    func testCancellingANightKeepsNothingAndItDoesNotComeBack() async throws {
        let h = try await Harness(linked: true)
        h.noctis.nightStart = Date(timeIntervalSince1970: 1_800_000_100)
        await h.start()
        let remote = try XCTUnwrap(h.model.remote)
        let session = SleepSession(book: SleepBook(store: MemorySleepStore()), noctis: h.model)
        h.noctis.online = false
        session.receiveBoardNight(remote)
        await h.until("the report to fail") { !session.syncing }
        session.closeNight()
        XCTAssertFalse(session.showsScreen)
        XCTAssertTrue(session.isTracking, "closing the screen leaves the night running")
        h.noctis.online = true
        session.cancelNight()
        await h.until("the night to be cancelled") { session.state == .idle }
        XCTAssertTrue(session.book.nights.isEmpty)
        session.receiveBoardNight(remote)
        XCTAssertEqual(session.state, .idle)
    }

    @MainActor
    func testALeftReportComesHomeWithoutTheNightScreen() async throws {
        let h = try await Harness(linked: true)
        h.noctis.nightStart = Date(timeIntervalSince1970: 1_800_000_200)
        await h.start()
        let remote = try XCTUnwrap(h.model.remote)
        let session = SleepSession(book: SleepBook(store: MemorySleepStore()), noctis: h.model)
        h.noctis.online = false
        session.receiveBoardNight(remote)
        await h.until("the report to fail") { session.syncError != nil && !session.syncing }
        session.leaveReport()
        h.noctis.online = true
        session.getLeftReport(remote)
        await h.until("the report") { !session.fetchingReport }
        XCTAssertEqual(session.state, .idle)
        XCTAssertNil(session.reportError)
        XCTAssertEqual(session.book.nights.count, 1)
    }
}
