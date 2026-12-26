import Foundation
import XCTest
@testable import NoctisCore

/// Alarms on their way to the clock: what counts as set, what waits, and what is never sent.
@MainActor
final class AlarmSavingTests: XCTestCase {
    private let unanswered = "NOCTIS hasn’t confirmed. Check its screen and refresh before trying again."

    // MARK: A clock that stays quiet

    func testAQuietClockIsNotCalledOnlineOrBlamedOnItsSoftware() async throws {
        let h = try await Harness(linked: true)
        h.noctis.silentClock = true
        await h.start()
        XCTAssertTrue(h.model.clockSilent)
        XCTAssertTrue(h.model.outOfReach)
        XCTAssertEqual(h.model.outNote, Say.noAnswer)
        let outcome = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a")])
        guard case .failed(let message, _) = outcome else { return XCTFail("nothing can be set, got \(outcome)") }
        XCTAssertEqual(message, Say.noAnswer)
    }

    // MARK: What counts as set

    func testAnAlarmIsSetWhenTheClockDropsItsLightAndFillsInItsDate() async throws {
        let h = try await Harness(linked: true)
        h.noctis.keepsAlarmsLikeTheClock = true
        await h.start()
        let wanted = DeviceAlarm(id: "once", hour: 6, minute: 40, days: [], sunrise: 10)
        let outcome = await h.model.saveAlarmsWithOutcome([wanted])
        guard case .saved(let set) = outcome else { return XCTFail("the clock has it, got \(outcome)") }
        XCTAssertNil(set.first?.sunrise)
        XCTAssertNotNil(set.first?.date)
    }

    func testADifferentDateOrTimeIsStillAConflict() async throws {
        let now = Date()
        let asked = DeviceAlarm(id: "a", hour: 6, minute: 40, days: [], date: "20991231")
        var answer = asked
        answer.sunrise = 5
        XCTAssertTrue(asked.isConfirmed(by: answer, now: now))
        answer.date = "20991230"
        XCTAssertFalse(asked.isConfirmed(by: answer, now: now))
        answer = asked
        answer.minute = 45
        XCTAssertFalse(asked.isConfirmed(by: answer, now: now))
    }

    func testASkipThatIsOverIsNotMissedButARefusedOneIs() async throws {
        let now = Date()
        var asked = DeviceAlarm(id: "a", hour: 6, minute: 40, days: [1, 2, 3, 4, 5, 6, 7], omit: "20250101")
        var answer = asked
        answer.omit = nil
        XCTAssertTrue(asked.isConfirmed(by: answer, now: now), "the clock forgets a skip once its day is over")
        asked.omit = asked.nextOccurrenceDateKey(after: now)
        XCTAssertFalse(asked.isConfirmed(by: answer, now: now), "the clock did not take this skip")
    }

    // MARK: Changing it again

    func testAChangeMadeWhileOneIsOnItsWayIsNotLost() async throws {
        let gate = Gate()
        let h = try await Harness(linked: true, provider: { base in
            HookedProvider(base: base, beforeAlarms: { list in if list.first?.hour == 6 { try await gate.wait() } })
        })
        await h.start()
        let model = h.model
        let first = Task { await model.saveAlarmsWithOutcome([DeviceAlarm(id: "a", hour: 6, minute: 0)]) }
        await h.until("on its way") { model.isSavingAlarms }
        first.cancel()                                  // the screen that asked went away, or the finger came back
        let second = Task { () -> AlarmSaveOutcome in
            await model.alarmSaveEnds()
            return await model.saveAlarmsWithOutcome([DeviceAlarm(id: "a", hour: 8, minute: 0)])
        }
        await gate.open()
        guard case .saved = await first.value else { return XCTFail("a save that has begun runs to its end") }
        guard case .saved = await second.value else { return XCTFail("the newer time goes after it") }
        XCTAssertEqual(h.noctis.alarms.map(\.hour), [8])
        XCTAssertNil(model.local.pendingAlarms)
    }

    func testAStoppedSaveIsNotKeptToSendLater() async throws {
        let h = try await Harness(linked: true, provider: { base in
            HookedProvider(base: base, beforeAlarms: { _ in throw CancellationError() })
        })
        await h.start()
        guard case .failed = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a")]) else { return XCTFail("nothing was set") }
        XCTAssertNil(h.model.local.pendingAlarms)
    }

    // MARK: No answer, and no

    func testNoConfirmationIsNotAConflictAndTheAlarmWaits() async throws {
        for text in [unanswered, "NOCTIS is syncing. Try again in a moment.", "Temporary server error. Please try again."] {
            let h = try await Harness(linked: true)
            await h.start()
            h.noctis.errorForNext = text
            let outcome = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a", hour: 6)])
            guard case .failed(_, let stale) = outcome else { return XCTFail("\(text) gave \(outcome)") }
            XCTAssertTrue(stale)
            XCTAssertEqual(h.model.local.pendingAlarms?.first?.hour, 6)
        }
    }

    func testTheClocksOneSentenceIsAConflictOnlyWhenItsAlarmsMovedOn() async throws {
        let text = "NOCTIS could not validate or store this alarm. Refresh and check its date and time."
        let h = try await Harness(linked: true)
        h.noctis.refuses["alarms"] = text
        await h.start()
        let invalid = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a")])
        XCTAssertEqual(invalid, .failed(message: text, staleConnection: false))
        XCTAssertNil(h.model.local.pendingAlarms)

        h.noctis.alarms = [DeviceAlarm(id: "b", hour: 9)]
        h.noctis.revision += 1
        guard case .conflict(let latest, _, let message) = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a")]) else {
            return XCTFail("the alarms were changed on the clock")
        }
        XCTAssertEqual(latest.map(\.id), ["b"])
        XCTAssertEqual(message, Say.alarmsMoved)
    }

    // MARK: What is said about a change

    func testEveryChangeSaysWhatReallyHappened() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        let alarm = DeviceAlarm(id: "a", hour: 6, minute: 45, days: [1, 2, 3, 4, 5])
        var said = h.model.toastCount
        _ = await h.model.saveAlarmsWithOutcome([alarm])
        XCTAssertEqual(h.model.toastCount, said, "a set alarm has its own moment on screen")
        var off = alarm
        off.on = false
        _ = await h.model.saveAlarmsWithOutcome([off])
        XCTAssertEqual(h.model.toast, "\(AlarmChange.time(alarm)) alarm is off")
        _ = await h.model.saveAlarmsWithOutcome([])
        XCTAssertEqual(h.model.toast, "\(AlarmChange.time(alarm)) alarm deleted")
        said = h.model.toastCount
        _ = await h.model.saveAlarmsWithOutcome([])
        XCTAssertEqual(h.model.toastCount, said, "nothing changed, nothing to say")
    }

    func testAWaitingChangeCanBeCalledOff() async throws {
        let h = try await waiting()
        XCTAssertNotNil(h.model.waitingAlarmSummary)
        XCTAssertTrue(h.model.cancelWaitingAlarms())
        XCTAssertNil(h.model.waitingAlarms)
        XCTAssertFalse(h.model.alarmsWaiting)
        await h.model.refreshAndWait()
        XCTAssertFalse(h.noctis.alarms.contains { $0.id == "a" }, "a cancelled change is not sent later")
    }

    // MARK: Alarms that wait

    /// A linked phone with one alarm it could not send.
    private func waiting() async throws -> Harness {
        let h = try await Harness(linked: true)
        h.noctis.enforceRevision = true
        await h.start()
        h.noctis.online = false
        _ = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a", hour: 6, minute: 5)])
        XCTAssertNotNil(h.model.local.pendingAlarms)
        h.noctis.online = true
        return h
    }

    func testWaitingAlarmsSurviveARefusalThatPasses() async throws {
        let h = try await waiting()
        for text in [unanswered, "Close the screen on NOCTIS or dismiss the ringing alarm before saving."] {
            h.noctis.refuses["alarms"] = text
            await h.model.refreshAndWait()
            XCTAssertNotNil(h.model.local.pendingAlarms, text)
        }
        h.noctis.refuses = [:]
        await h.model.refreshAndWait()
        XCTAssertNil(h.model.local.pendingAlarms)
        XCTAssertEqual(h.model.toast, Say.alarmsLanded, "it is said when a waiting change arrives")
        XCTAssertFalse(h.model.alarmsWaiting)
        XCTAssertEqual(h.noctis.alarms.map(\.minute), [5])
    }

    func testWaitingAlarmsAreDroppedWhenTheClocksAlarmsChanged() async throws {
        let h = try await waiting()
        h.noctis.alarms = [DeviceAlarm(id: "b", hour: 9)]
        h.noctis.revision += 1
        await h.model.refreshAndWait()
        XCTAssertNil(h.model.local.pendingAlarms)
        XCTAssertEqual(h.noctis.alarms.map(\.id), ["b"], "an edit on the clock is never overwritten")
        XCTAssertEqual(h.model.toast, Say.queuedAlarmsDropped)
    }

    func testAlarmsWhoseAnswerGotLostAreNotSentTwice() async throws {
        let h = try await waiting()
        h.noctis.alarms = [DeviceAlarm(id: "a", hour: 6, minute: 5)]
        h.noctis.revision += 1
        let sent = h.noctis.ops.filter { $0 == "alarms" }.count
        await h.model.refreshAndWait()
        XCTAssertNil(h.model.local.pendingAlarms)
        XCTAssertEqual(h.noctis.ops.filter { $0 == "alarms" }.count, sent)
        XCTAssertNotEqual(h.model.toast, Say.queuedAlarmsDropped)
    }

    func testUnlinkingDropsTheWaitingAlarms() async throws {
        let h = try await waiting()
        await h.model.unlink()
        XCTAssertNil(h.model.local.pendingAlarms)
        XCTAssertNil(h.model.local.pendingAlarmsBaseRevision)
    }

    func testRefusedSettingsAndPeopleDoNotHoldUpTheAlarms() async throws {
        let h = try await waiting()
        h.noctis.refuses = ["settings": "Owner access required.", "contacts": "Owner access required."]
        h.model.saveAi(AiSettings(nickname: "Gelo", about: "Early shifts."), confirm: nil)
        h.model.saveContacts([Contact(name: "Maya", email: "maya@example.com")])
        await h.model.refreshAndWait()
        await h.until("the alarms") { h.model.local.pendingAlarms == nil }
        XCTAssertEqual(h.noctis.alarms.map(\.minute), [5])
        XCTAssertEqual(h.model.local.ai.about, "Early shifts.", "what the owner wrote stays on the phone")
        XCTAssertFalse(h.model.hasPendingChanges)

        let asked = h.noctis.ops.filter { $0 == "settings" || $0 == "contacts" }.count
        let said = h.model.toastCount
        await h.model.refreshAndWait()
        XCTAssertEqual(h.noctis.ops.filter { $0 == "settings" || $0 == "contacts" }.count, asked, "not asked again")
        XCTAssertEqual(h.model.toastCount, said, "and not said again")

        h.noctis.refuses = [:]
        h.model.saveAi(AiSettings(nickname: "Gelo", about: "Late shifts."), confirm: nil)
        await h.until("a new edit goes out") { h.noctis.settings.about == "Late shifts." }
    }

    // MARK: Which day

    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    func testDatesAreWrittenTheSameOnAPhoneWithAnotherCalendar() async throws {
        for identifier in [Calendar.Identifier.buddhist, .japanese, .islamicUmmAlQura] {
            var phone = Calendar(identifier: identifier)
            phone.timeZone = utc.timeZone
            let now = date(12, 21)
            XCTAssertEqual(DeviceAlarm.dateKey(for: now, calendar: phone), "20261212")
            var alarm = DeviceAlarm(id: "a", hour: 7, minute: 30, days: [])
            alarm.setOneOffDate(date(14, 12), calendar: phone)
            XCTAssertEqual(alarm.date, "20261214")
            XCTAssertEqual(alarm.oneOffDate(calendar: phone), date(14, 7, 30))
            XCTAssertEqual(alarm.next(after: now, calendar: phone), date(14, 7, 30))
            XCTAssertEqual(DeviceAlarm.friendlyDateKey("20261214", now: now, calendar: phone), "Mon 14 Dec")
            XCTAssertEqual(Words.tomorrowKey(from: now, calendar: phone), "2026-12-13")
            XCTAssertEqual(Words.dayLabel("2026-12-13", now: now, calendar: phone), "Tomorrow")
        }
    }

    func testTheComingMorningIsTodayAfterMidnight() async throws {
        XCTAssertEqual(Words.comingMorningKey(from: date(12, 23), calendar: utc), "2026-12-13")
        XCTAssertEqual(Words.comingMorningKey(from: date(13, 1), calendar: utc), "2026-12-13")
        XCTAssertEqual(Words.comingMorningKey(from: date(13, 5), calendar: utc), "2026-12-14")
    }

    func testAnAlarmThatAlreadyRangMovesOn() async throws {
        let rang = DeviceAlarm(id: "a", hour: 7, days: [], date: "20261212", omit: "20261212")
        let next = rang.movedOn(after: date(12, 9), calendar: utc)
        XCTAssertEqual(next.date, "20261213")
        XCTAssertNil(next.omit)
        XCTAssertEqual(rang.movedOn(after: date(12, 6), calendar: utc), rang, "still to come")
        let weekly = DeviceAlarm(id: "b", hour: 7)
        XCTAssertEqual(weekly.movedOn(after: date(12, 9), calendar: utc), weekly)
    }

    func testOnlyTheVeryNextRepeatingAlarmCanBeSkipped() async throws {
        let every = [1, 2, 3, 4, 5, 6, 7], now = date(12, 21)
        let early = DeviceAlarm(id: "early", hour: 6, days: every)
        let late = DeviceAlarm(id: "late", hour: 8, days: every)
        let once = DeviceAlarm(id: "once", hour: 5, days: [])
        XCTAssertTrue(early.canSkip(among: [early, late], after: now, calendar: utc))
        XCTAssertFalse(late.canSkip(among: [early, late], after: now, calendar: utc), "another alarm rings first")
        XCTAssertFalse(once.canSkip(among: [once, early], after: now, calendar: utc), "it rings once")
        var skipped = early
        skipped.omit = "20261213"
        XCTAssertTrue(skipped.isSkipped(after: now, calendar: utc))
        XCTAssertFalse(late.canSkip(among: [skipped, late], after: now, calendar: utc), "one skip at a time")
        var off = early
        off.on = false
        XCTAssertTrue(late.canSkip(among: [off, late], after: now, calendar: utc))
    }

    // MARK: Deleting, and Apple Health

    func testDeletingSaysWhenNoctisCouldNotBeAskedToForget() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.noctis.online = false
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .doneButNotForgotten)
        XCTAssertTrue(h.store.cleared)
        XCTAssertFalse(h.model.linked)
        XCTAssertNil(h.model.person)
    }

    func testAskingForHealthNeedsNoNightAndDeletingClearsIt() async throws {
        let health = FakeHealth()
        let h = try await Harness()
        let model = AppModel(account: h.account, store: h.store, secrets: h.secrets, weather: h.weather,
                             bridges: RelayBridgeProvider(relay: h.relay), externalSleep: health)
        XCTAssertEqual(model.externalSleepAccess, .notAsked)
        await model.requestExternalSleepAccess()
        XCTAssertEqual(model.externalSleepAccess, .requestedNoData, "answered, even when Apple says nothing about the answer")
        health.access = .allowed
        await model.requestExternalSleepAccess()
        XCTAssertEqual(model.externalSleepAccess, .allowed)
        _ = await model.deleteEverything()
        XCTAssertEqual(model.externalSleepAccess, .notAsked)
        XCTAssertNil(model.current)
    }
}

@MainActor
private final class FakeHealth: ExternalSleepSource {
    var access: HealthAccess = .notAsked
    func requestAccess() async -> Bool { true }
    func readSleepSummary(from start: Date, to end: Date) async -> ExternalSleepSummary? { nil }
}

/// Holds a request until the test lets it go.
private actor Gate {
    private var isOpen = false
    func open() { isOpen = true }
    func wait() async throws { while !isOpen { try await Task.sleep(for: .milliseconds(3)) } }
}
