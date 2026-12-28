import Foundation
import XCTest
@testable import NoctisCore

@MainActor
final class AppModelTests: XCTestCase {
    func testReceiptSurvivesUpgradeButCannotAuthorizeEdits() async throws {
        let h = try await Harness(linked: true)
        h.noctis.takesAlarms = true
        h.noctis.alarms = [DeviceAlarm(hour: 6, minute: 35)]
        await h.start()
        let data = try JSONEncoder().encode(h.store.current)
        let saved = try JSONDecoder().decode(LocalData.self, from: data)
        XCTAssertEqual(saved.alarmReceipt?.alarms.first?.minute, 35)
        XCTAssertEqual(saved.alarmReceipt?.linkedAt, h.model.link?.linkedAt)
        let returning = AppModel(account: h.account, store: h.store, secrets: h.secrets, weather: h.weather,
                                 bridges: RelayBridgeProvider(relay: h.relay))
        returning.start()
        XCTAssertEqual(returning.gate, .main)
        XCTAssertEqual(returning.displayedAlarms?.first?.minute, 35)
        XCTAssertNil(returning.alarms)
        await h.model.unlink()
        XCTAssertNil(h.model.displayedAlarms)
        XCTAssertNil(h.store.current.alarmReceipt)
        XCTAssertNil(h.model.alarmsConfirmedAt)
    }

    func testCachedTimeAndMismatchedAcknowledgement() async throws {
        let h = try await Harness(linked: true)
        h.noctis.confirmed = 1_800_000_000
        h.noctis.ignoreAlarmWrite = true
        await h.start()
        XCTAssertEqual(h.model.alarmsConfirmedAt?.timeIntervalSince1970, 1_800_000_000)
        let result = await h.model.saveAlarmsWithOutcome([DeviceAlarm()])
        guard case .conflict = result else { return XCTFail("Must not confirm a different alarm list") }
        XCTAssertEqual(h.model.displayedAlarms, [])
    }

    func testBrightnessOnlyWhenReportedAndWithinLimits() async throws {
        let h = try await Harness(linked: true)
        h.noctis.brightness = 45
        await h.start()
        await h.model.setClockControl(.brightness, to: 0)
        await h.model.setClockControl(.volume, to: 40)
        XCTAssertFalse(h.noctis.ops.contains("control"))
        await h.model.setClockControl(.brightness, to: 65)
        XCTAssertEqual(h.model.remote?.brightness, 65)
    }

    func testSkipAndUndoNextAlarm() async throws {
        let h = try await Harness(linked: true)
        let alarm = DeviceAlarm(id: "a1", hour: 7, minute: 0, days: [1, 2, 3, 4, 5], window: 20, on: true)
        h.noctis.alarms = [alarm]
        await h.start()

        let ringAt = try XCTUnwrap(alarm.next(after: Date()))
        let skipped = await h.model.skipNextAlarm(alarm, at: ringAt)
        XCTAssertTrue(skipped)
        XCTAssertNotNil(h.model.alarms?.first?.omit)
        let undone = await h.model.undoSkipAlarm()
        XCTAssertTrue(undone)
        XCTAssertNil(h.model.alarms?.first?.omit)
    }

    // MARK: gate and start

    func testNewPhoneShowsWelcomeThenSetupThenMain() async throws {
        let h = try await Harness(signedIn: false, onboarded: false)
        h.model.start()
        XCTAssertEqual(h.model.gate, .welcome)
        h.model.continueAsGuest()
        XCTAssertEqual(h.model.gate, .setup)
        h.model.finishSetup()
        XCTAssertEqual(h.model.gate, .main)
        XCTAssertTrue(h.store.current.onboarded && h.store.current.guest, "kept on the phone")
    }

    func testSignedInOwnerSkipsWelcome() async throws {
        let h = try await Harness(signedIn: true, onboarded: false)
        h.model.start()
        XCTAssertEqual(h.model.gate, .setup)
        XCTAssertEqual(h.model.person?.firstName, "Angelo")
    }

    func testSignInDefaultsWhatNoctisCallsThem() async throws {
        let h = try await Harness(signedIn: false)
        h.model.start()
        XCTAssertEqual(h.model.name, "")
        try await h.model.signIn(email: "a@b.co", password: "12345678")
        XCTAssertEqual(h.model.local.ai.nickname, "Angelo")
        XCTAssertEqual(h.model.name, "Angelo")
        XCTAssertFalse(h.model.local.aiPending, "a default is not a change to send")
        var ai = h.model.local.ai
        ai.nickname = "Gelo"
        h.model.saveAi(ai)
        XCTAssertEqual(h.model.name, "Gelo")
    }

    func testNothingLinkedMeansUnlinkedAndTheForecastLoads() async throws {
        let h = try await Harness(signedIn: true, linked: false)
        await h.start()
        XCTAssertEqual(h.model.reach, .unlinked)
        XCTAssertEqual(h.model.weatherState, .ready)
        XCTAssertEqual(h.model.morning?.place, "Limassol")
        XCTAssertEqual(h.weather.guessCalls, ["Asia/Nicosia"])
        XCTAssertEqual(h.model.local.place?.name, "Limassol", "the guess is kept")
        XCTAssertEqual(h.noctis.ops, [])
    }

    func testALinkedPhoneChecksNoctisAndTheCalendar() async throws {
        let h = try await Harness(linked: true)
        h.noctis.settings.nickname = "Angelo"
        h.noctis.calendar = Conn(available: true, linked: true, account: "angelo@example.com")
        h.noctis.events = [CalendarEvent(title: "Dentist", start: "2026-12-13 09:30", allDay: false)]
        h.model.start()
        XCTAssertEqual(h.model.reach, .checking)
        await h.until("online") { h.model.reach == .online && h.model.events != nil }
        XCTAssertEqual(h.model.remote?.calendar.account, "angelo@example.com")
        XCTAssertEqual(h.model.events?.first?.title, "Dentist")
        XCTAssertEqual(h.noctis.ops, ["hello", "events"])
        XCTAssertEqual(h.noctis.lastWho?["name"].stringValue, "Angelo Alfano")
    }

    func testNoCalendarMeansNoEventsRequest() async throws {
        let h = try await Harness(linked: true)
        h.noctis.settings.nickname = "Angelo"
        await h.start()
        XCTAssertEqual(h.model.reach, .online)
        XCTAssertNil(h.model.events)
        XCTAssertEqual(h.noctis.ops, ["hello"])
    }

    // MARK: Apple Calendar

    func testAppleCalendarShowsWithGoogleAndGoesToNoctis() async throws {
        let h = try await Harness(linked: true)
        let soon = Date().addingTimeInterval(3 * 3600)
        h.calendar.list = [DeviceEvent(title: "Swim", start: soon, allDay: false),
                           DeviceEvent(title: "Mum’s birthday", start: Date(), allDay: true)]
        h.noctis.calendar = Conn(available: true, linked: true, account: "a@example.com")
        h.noctis.events = [CalendarEvent(title: "Dentist", start: "2099-01-01 09:30", allDay: false)]
        await h.start()
        XCTAssertNil(h.noctis.agenda, "nothing goes to NOCTIS before the owner turns it on")

        let ok = await h.model.connectAppleCalendar()
        XCTAssertTrue(ok)
        XCTAssertEqual(h.calendar.asked, 1)
        XCTAssertTrue(h.model.appleCalendarOn)
        XCTAssertEqual(h.model.appleEvents?.count, 2)
        XCTAssertEqual(h.model.events?.map(\.title).last, "Dentist", "both calendars, in time order")
        XCTAssertTrue(h.model.events?.contains { $0.title == "Swim" } == true)
        await h.until("sent to NOCTIS") { h.noctis.agenda?.count == 2 }
        let swim = h.noctis.agenda?.first { $0["title"].stringValue == "Swim" }
        XCTAssertEqual(swim?["at"].double ?? 0, soon.timeIntervalSince1970.rounded(), accuracy: 1, "a timed event goes as its instant")
        let birthday = h.noctis.agenda?.first { $0["allday"].boolValue }
        XCTAssertEqual(birthday?["date"].stringValue.count, 10, "an all-day event goes as its date")
    }

    func testAnUnchangedAppleCalendarIsNotSentAgain() async throws {
        let h = try await Harness(linked: true)
        h.calendar.list = [DeviceEvent(title: "Swim", start: Date().addingTimeInterval(3600), allDay: false)]
        await h.start()
        await h.model.connectAppleCalendar()
        await h.until("sent") { h.noctis.agenda != nil }
        await h.until("settled") { !h.model.isRefreshing }
        let sent = h.noctis.ops.filter { $0 == "agenda" }.count
        h.model.refresh(force: true)
        await h.until("second look") { !h.model.isRefreshing }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.noctis.ops.filter { $0 == "agenda" }.count, sent)
    }

    func testTurningAppleCalendarOffTellsNoctisOnce() async throws {
        let h = try await Harness(linked: true)
        h.calendar.list = [DeviceEvent(title: "Swim", start: Date().addingTimeInterval(3600), allDay: false)]
        await h.start()
        await h.model.connectAppleCalendar()
        await h.until("sent") { h.noctis.agenda != nil }
        await h.model.disconnectAppleCalendar()
        XCTAssertNil(h.model.appleEvents)
        XCTAssertFalse(h.model.appleCalendarOn)
        XCTAssertNil(h.noctis.agenda, "NOCTIS drops what it had")
        XCTAssertEqual(h.model.toast, Say.appleCalendarOff)
    }

    func testRefusedCalendarAccessSendsNothing() async throws {
        let h = try await Harness(linked: true)
        h.calendar.grants = false
        h.calendar.list = [DeviceEvent(title: "Swim", start: Date().addingTimeInterval(3600), allDay: false)]
        await h.start()
        let ok = await h.model.connectAppleCalendar()
        XCTAssertFalse(ok)
        XCTAssertEqual(h.model.appleCalendarAccess, .denied)
        XCTAssertFalse(h.model.local.appleCalendar)
        XCTAssertNil(h.model.appleEvents)
        XCTAssertEqual(h.model.toast, Say.appleCalendarDenied)
        XCTAssertFalse(h.noctis.ops.contains("agenda"))
    }

    func testAppleCalendarWorksWithoutALinkedNoctis() async throws {
        let h = try await Harness(linked: false)
        h.calendar.list = [DeviceEvent(title: "Swim", start: Date().addingTimeInterval(3600), allDay: false)]
        await h.start()
        await h.model.connectAppleCalendar()
        XCTAssertEqual(h.model.events?.first?.title, "Swim", "the app shows it even before NOCTIS is linked")
        XCTAssertEqual(h.noctis.ops, [])
    }

    // MARK: linking

    func testLinkingRunsInTheModelAndLandsOnline() async throws {
        let h = try await Harness(linked: false)
        h.noctis.board = "Bedroom NOCTIS"
        h.noctis.settings = AiSettings(nickname: "Gelo", personality: .calm, voice: .skye, length: .short, about: "Runs a company.")
        await h.start()
        h.model.pair(code: "481 293")
        XCTAssertEqual(h.model.pairing, .working)
        h.model.pair(code: "481293")                      // a second tap while working does nothing
        XCTAssertEqual(h.model.pairing, .working)
        await h.until("online") { h.model.reach == .online }
        XCTAssertEqual(h.model.pairing, .idle)
        XCTAssertEqual(h.model.link?.board, "Bedroom NOCTIS")
        XCTAssertEqual(h.model.boardName, "Bedroom NOCTIS")
        XCTAssertNotNil(h.secrets.loadLink(), "in the Keychain")
        // a phone that never changed a setting takes NOCTIS's, and the first look is the only contact
        XCTAssertEqual(h.model.local.ai.personality, .calm)
        XCTAssertEqual(h.model.local.ai.voice, .skye)
        XCTAssertEqual(h.model.local.ai.nickname, "Gelo")
        XCTAssertFalse(h.model.local.aiPending)
        XCTAssertEqual(h.noctis.ops, ["hello"])
        XCTAssertEqual(h.model.toast, Say.linked)
    }

    func testSettingsChosenBeforeLinkingGoToNoctis() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        h.model.saveAi(AiSettings(nickname: "Angelo", personality: .professional, voice: .alvin, length: .detail, about: "Student."))
        h.model.saveContacts([Contact(name: "Mum", email: "mum@example.com")])
        XCTAssertEqual(h.model.toast, Say.savedOnPhone)
        XCTAssertEqual(h.noctis.ops, [], "nothing to send to yet")
        h.model.pair(code: h.noctis.code)
        await h.until("settings arrived") { h.model.reach == .online && !h.model.local.aiPending && !h.model.local.contactsPending }
        XCTAssertEqual(h.noctis.settings.personality, .professional)
        XCTAssertEqual(h.noctis.settings.voice, .alvin)
        XCTAssertEqual(h.noctis.contacts, [Contact(name: "Mum", email: "mum@example.com")])
    }

    func testAWrongCodeLeavesThePhoneUnlinkedWithWordsToActOn() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        h.model.pair(code: "000000")
        await h.until("failure") { h.model.pairing != .working }
        XCTAssertEqual(h.model.pairing, .failed(BridgeError.noAnswerToCode.message))
        XCTAssertFalse(h.model.linked)
        XCTAssertEqual(h.model.reach, .unlinked)
        h.model.dismissPairingError()
        XCTAssertEqual(h.model.pairing, .idle)
        h.model.pair(code: "12")
        await h.until("failure") { h.model.pairing != .working }
        XCTAssertEqual(h.model.pairing, .failed(BridgeError.invalidCode.message))
    }

    func testALinkThatCannotBeSavedIsNotKept() async throws {
        let h = try await Harness(linked: false)
        h.secrets.failSaving = true
        await h.start()
        h.model.pair(code: h.noctis.code)
        await h.until("failure") { h.model.pairing != .working }
        XCTAssertFalse(h.model.linked)
        if case .failed(let text) = h.model.pairing { XCTAssertTrue(text.contains("save")) } else { XCTFail("should fail") }
    }

    // MARK: offline changes

    func testChangesMadeOfflineWaitAndGoAtTheNextContact() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.noctis.online = false
        var ai = h.model.local.ai
        ai.personality = .calm
        ai.about = "I like quiet mornings."
        h.model.saveAi(ai, confirm: Say.settingsSaved)
        XCTAssertTrue(h.model.local.aiPending)
        XCTAssertTrue(h.model.hasPendingChanges)
        await h.until("saved for later") { h.model.toast == Say.savedForLater }
        XCTAssertEqual(h.model.reach, .offline)
        XCTAssertEqual(h.model.reachNote, BridgeError.noAnswer.message)
        XCTAssertEqual(h.model.local.ai.personality, .calm, "kept on the phone")
        XCTAssertEqual(h.noctis.settings.personality, .warm)

        h.noctis.online = true
        h.model.refresh(force: true)
        await h.until("sent") { !h.model.local.aiPending && h.model.reach == .online }
        XCTAssertEqual(h.noctis.settings.personality, .calm)
        XCTAssertEqual(h.noctis.settings.about, "I like quiet mornings.")
        XCTAssertFalse(h.model.hasPendingChanges)
    }

    func testAnEditMadeWhileAnotherIsOnItsWayIsNotLost() async throws {
        var model: AppModel?
        let h = try await Harness(linked: true, provider: { base in
            HookedProvider(base: base, afterSettings: { sent in
                guard sent.about == "first" else { return }
                await MainActor.run {                      // the owner keeps typing while "first" is in flight
                    var ai = model!.local.ai
                    ai.about = "second"
                    model!.saveAi(ai, confirm: nil)
                }
            })
        })
        model = h.model
        await h.start()
        var ai = h.model.local.ai
        ai.about = "first"
        h.model.saveAi(ai, confirm: nil)
        await h.until("both sent") { !h.model.local.aiPending && h.noctis.settings.about == "second" }
        XCTAssertEqual(h.model.local.ai.about, "second")
        XCTAssertEqual(h.noctis.settings.about, "second")
    }

    func testWhatNoctisChangedByVoiceComesBackUnlessEditsAreWaiting() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.noctis.settings.personality = .calm            // "be calmer"
        h.model.refresh(force: true)
        await h.until("adopted") { h.model.local.ai.personality == .calm }

        h.noctis.online = false
        var ai = h.model.local.ai
        ai.voice = .alvin
        h.model.saveAi(ai, confirm: nil)
        await h.until("offline") { h.model.reach == .offline }
        h.noctis.online = true
        h.noctis.settings.personality = .professional       // changed on NOCTIS meanwhile
        h.noctis.settings.voice = .emily
        h.model.refresh(force: true)
        await h.until("sent") { !h.model.local.aiPending && h.model.reach == .online }
        XCTAssertEqual(h.noctis.settings.voice, .alvin, "the phone's waiting edit goes first")
        XCTAssertEqual(h.model.local.ai.voice, .alvin)
    }

    func testNoctisLearnsTheNameWhenItHasNone() async throws {
        let h = try await Harness(linked: true)                 // NOCTIS has no nickname; the owner signed in as Angelo
        h.model.start()
        await h.until("nickname sent") { h.noctis.settings.nickname == "Angelo" && h.model.reach == .online && !h.model.local.aiPending }
    }

    func testPeopleAreCleanedKeptAndAdopted() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.model.saveContacts([Contact(name: " Mum ", email: "mum@example.com"), Contact(name: "Bad", email: "nope"),
                              Contact(name: "mum", email: "other@example.com")])
        await h.until("sent") { !h.model.local.contactsPending }
        XCTAssertEqual(h.model.local.contacts, [Contact(name: "Mum", email: "mum@example.com")])
        XCTAssertEqual(h.noctis.contacts, h.model.local.contacts)
        XCTAssertEqual(h.model.toast, Say.peopleUpdated)
    }

    // MARK: staying out of "Checking"

    func testManyRefreshesAreOneAskAndNeverLeaveItStuckOnChecking() async throws {
        let h = try await Harness(linked: true)
        h.model.start()
        for _ in 0..<5 { h.model.refresh() }
        await h.until("online") { h.model.reach == .online && !h.model.isRefreshing }
        XCTAssertEqual(h.noctis.ops.filter { $0 == "hello" }.count, 1)
        // a refresh that is asked for with force while one runs runs once more after it
        h.model.refresh(force: true)
        h.model.refresh(force: true)
        h.model.refresh(force: true)
        await h.until("quiet") { !h.model.isRefreshing && h.noctis.ops.filter { $0 == "hello" }.count >= 2 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertLessThanOrEqual(h.noctis.ops.filter { $0 == "hello" }.count, 3)
        XCTAssertEqual(h.model.reach, .online)
    }

    func testCallsCloseTogetherAreSkippedUnlessForced() async throws {
        let (relay, noctis) = FakeRelay.withNoctis()
        let account = FakeAccount(), store = MemoryStore(), secrets = MemorySecrets()
        account.current = account.signInResult
        let link = try await Pairing.pair(code: noctis.code, relay: relay)
        try secrets.saveLink(link)
        let model = AppModel(account: account, store: store, secrets: secrets, weather: FakeWeather(),
                             bridges: RelayBridgeProvider(relay: relay), refreshInterval: 60)
        model.start()
        await Harness.until(model) { model.reach == .online && !model.isRefreshing }
        model.appBecameActive()
        model.appBecameActive()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(noctis.ops.filter { $0 == "hello" }.count, 1, "a minute hasn't passed")
        model.signInSheetClosed()
        await Harness.until(model) { noctis.ops.filter { $0 == "hello" }.count == 2 && !model.isRefreshing }
    }

    func testOfflineThenBackOnlineChecksAgain() async throws {
        let h = try await Harness(linked: true)
        h.noctis.online = false
        h.model.start()
        await h.until("offline") { h.model.reach == .offline }
        XCTAssertEqual(h.model.reachNote, BridgeError.noAnswer.message)
        h.noctis.online = true
        h.model.connectionChanged(online: true)
        await h.until("online") { h.model.reach == .online }
        XCTAssertNil(h.model.reachNote)
    }

    func testNoConnectionAndRateLimitAreSaidInWords() async throws {
        let h = try await Harness(linked: true)
        h.relay.postFailure = .unreachable
        h.model.start()
        await h.until("offline") { h.model.reach == .offline }
        XCTAssertEqual(h.model.reachNote, "No connection. Check this phone is online.")
        h.relay.postFailure = .rateLimited
        h.model.refresh(force: true)
        await h.until("rate") { h.model.reachNote == BridgeError.rateLimited.message }
    }

    // MARK: unlinking and forgetting

    func testNoctisForgettingThePhoneIsSaidAndClearsTheLink() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.noctis.errorForNext = "unlinked"
        h.model.refresh(force: true)
        await h.until("forgotten") { !h.model.linked }
        XCTAssertEqual(h.model.reach, .unlinked)
        XCTAssertEqual(h.model.reachNote, Say.forgotten)
        XCTAssertNil(h.secrets.loadLink())
        // and the phone can link again
        h.model.pair(code: h.noctis.code)
        await h.until("online again") { h.model.reach == .online }
        XCTAssertNil(h.model.reachNote)
    }

    func testAnUnansweringNoctisCanAlwaysBeUnlinked() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.noctis.online = false
        await h.model.unlink()
        XCTAssertFalse(h.model.linked)
        XCTAssertEqual(h.model.reach, .unlinked)
        XCTAssertEqual(h.model.toast, Say.unlinkedHere)
        XCTAssertNil(h.secrets.loadLink())
    }

    func testUnlinkingTellsNoctisAndStopsAskingThings() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        await h.model.unlink()
        XCTAssertEqual(h.noctis.ops.last, "unlink")
        XCTAssertEqual(h.noctis.channels, [])
        XCTAssertEqual(h.model.toast, Say.unlinked)
        XCTAssertNil(h.model.remote)
        XCTAssertFalse(h.model.isUnlinking)
        let before = h.noctis.ops.count
        h.model.refresh(force: true)
        try await Task.sleep(for: .milliseconds(80))
        XCTAssertEqual(h.noctis.ops.count, before)
    }

    // MARK: deleting everything

    func testDeletingGoesInTheRightOrder() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.model.saveAi(AiSettings(nickname: "A", about: "x"), confirm: nil)
        await h.until("sent") { !h.model.local.aiPending }
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(h.noctis.ops.last, "unlink", "NOCTIS forgot the phone first")
        XCTAssertEqual(h.account.log.last, "delete")
        XCTAssertTrue(h.store.cleared)
        XCTAssertNil(h.secrets.loadLink())
        XCTAssertNil(h.model.person)
        XCTAssertFalse(h.model.linked)
        XCTAssertEqual(h.model.gate, .welcome)
        XCTAssertEqual(h.model.local, LocalData())
    }

    func testDeletingThatNeedsAFreshSignInKeepsThePhoneUntilItSucceeds() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        h.account.deleteErrors = [.needsRecentSignIn]
        let first = await h.model.deleteEverything()
        XCTAssertEqual(first, .needsRecentSignIn)
        XCTAssertFalse(h.noctis.ops.contains("unlink"), "the account goes first, so nothing is erased until it can be")
        XCTAssertNotNil(h.secrets.loadLink())
        XCTAssertFalse(h.store.cleared, "the phone is cleared last")
        XCTAssertNotNil(h.model.person)
        try await h.account.reauthenticate(.password("secret"))
        let second = await h.model.deleteEverything()
        XCTAssertEqual(second, .done)
        XCTAssertEqual(h.account.log.filter { $0 == "delete" }.count, 2)
        XCTAssertTrue(h.store.cleared)
        XCTAssertEqual(h.noctis.ops.filter { $0 == "unlink" }.count, 1, "NOCTIS isn't asked twice")
    }

    func testDeletingThatFailsKeepsTheAccountAndSaysWhy() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        h.account.deleteErrors = [.offline]
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .failed(AccountError.offline.message))
        XCTAssertFalse(h.store.cleared)
        XCTAssertNotNil(h.model.person)
    }

    func testAGuestCanClearThePhone() async throws {
        let h = try await Harness(signedIn: false, linked: true)
        h.model.continueAsGuest()
        await h.start()
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .done)
        XCTAssertFalse(h.account.log.contains("delete"))
        XCTAssertTrue(h.store.cleared)
    }

    func testSigningOutKeepsTheLinkAndSettings() async throws {
        let h = try await Harness(linked: true)
        await h.start()
        await h.model.signOut()
        XCTAssertEqual(h.model.gate, .welcome, "signing out goes back to the first screen")
        XCTAssertNotNil(h.secrets.loadLink())
        XCTAssertTrue(h.model.linked)
    }

    // MARK: agreeing to share with NOCTIS's services

    func testNothingIsSentAndNoCodeIsTriedBeforeTheOwnerAgrees() async throws {
        let h = try await Harness(linked: false, sharing: false)
        await h.start()
        XCTAssertFalse(h.model.sharingAllowed)
        h.model.pair(code: h.noctis.code)
        XCTAssertEqual(h.model.pairing, .failed(Say.agreeFirst))
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertFalse(h.model.linked)
        XCTAssertEqual(h.relay.postCount, 0, "nothing went to the relay")
        h.model.allowSharing()
        XCTAssertTrue(h.model.sharingAllowed)
        h.model.dismissPairingError()
        h.model.pair(code: h.noctis.code)
        await h.until("linked") { h.model.linked }
    }

    func testTheAgreementIsKeptOnThePhoneAndOldFilesStillRead() async throws {
        let h = try await Harness(linked: false, sharing: false)
        h.model.start()
        h.model.allowSharing()
        XCTAssertNotNil(h.store.current.sharingAllowedAt)
        let old = #"{"guest":true,"onboarded":true}"#.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(LocalData.self, from: old)
        XCTAssertNil(decoded.sharingAllowedAt, "a file from before the question has no agreement")
        let again = try JSONDecoder().decode(LocalData.self, from: try JSONEncoder().encode(h.store.current))
        XCTAssertEqual(again.sharingAllowedAt, h.store.current.sharingAllowedAt)
    }

    func testTakingTheAgreementBackAsksNoctisToForgetAndUnlinks() async throws {
        let h = try await Harness(linked: true)
        h.noctis.settings = AiSettings(nickname: "Gelo", personality: .calm, voice: .skye, length: .short, about: "Runs a company.")
        h.noctis.contacts = [Contact(name: "Maya", email: "maya@example.com")]
        h.noctis.calendar = Conn(available: true, linked: true, account: "a@example.com")
        h.noctis.gmail = Conn(available: true, linked: true, account: "a@example.com")
        var mine = h.model.local
        mine.ai = h.noctis.settings
        h.store.preload(mine)
        await h.start()
        XCTAssertEqual(h.model.reach, .online)

        let forgot = await h.model.withdrawSharing()

        XCTAssertTrue(forgot)
        XCTAssertEqual(h.noctis.settings.nickname, "")
        XCTAssertEqual(h.noctis.settings.about, "")
        XCTAssertEqual(h.noctis.settings.voice, .skye, "how NOCTIS sounds isn't personal, so it isn't reset")
        XCTAssertEqual(h.noctis.settings.personality, .calm)
        XCTAssertEqual(h.noctis.contacts, [])
        XCTAssertFalse(h.noctis.calendar.linked)
        XCTAssertFalse(h.noctis.gmail.linked)
        XCTAssertEqual(h.noctis.lastWho?["name"].stringValue, "", "the name and email it was given are replaced by nothing")
        XCTAssertEqual(h.noctis.lastWho?["email"].stringValue, "")
        XCTAssertEqual(h.noctis.ops.last, "unlink")
        XCTAssertEqual(h.noctis.channels, [])
        XCTAssertFalse(h.model.linked)
        XCTAssertFalse(h.model.sharingAllowed)
        XCTAssertEqual(h.model.toast, Say.sharingOff)
        XCTAssertEqual(h.model.local.ai.about, "Runs a company.", "what is on this phone stays on this phone")
    }

    func testDeletingEverythingAlsoAsksNoctisToForget() async throws {
        let h = try await Harness(linked: true)
        h.noctis.settings = AiSettings(nickname: "Gelo", about: "Runs a company.")
        h.noctis.contacts = [Contact(name: "Maya", email: "maya@example.com")]
        h.noctis.gmail = Conn(available: true, linked: true, account: "a@example.com")
        await h.start()
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(h.noctis.settings.nickname, "")
        XCTAssertEqual(h.noctis.settings.about, "")
        XCTAssertEqual(h.noctis.contacts, [])
        XCTAssertFalse(h.noctis.gmail.linked)
        XCTAssertEqual(h.noctis.ops.last, "unlink")
        let erasing = h.noctis.ops.drop { $0 != "hello" }.dropFirst()        // after the first look
        XCTAssertTrue(erasing.starts(with: ["forget", "hello", "settings", "contacts"]), "an older bridge: got \(Array(erasing))")
    }

    func testDeletingEverythingUsesOneForgetWhenTheBridgeKnowsIt() async throws {
        let h = try await Harness(linked: true)
        h.noctis.knowsForget = true
        h.noctis.settings = AiSettings(nickname: "Gelo", about: "Runs a company.")
        h.noctis.contacts = [Contact(name: "Maya", email: "maya@example.com")]
        h.noctis.calendar = Conn(available: true, linked: true, account: "a@example.com")
        await h.start()
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(h.noctis.ops.last, "forget", "one request wipes it, and the link goes with it")
        XCTAssertFalse(h.noctis.ops.contains("unlink"))
        XCTAssertEqual(h.noctis.settings.nickname, "")
        XCTAssertEqual(h.noctis.contacts, [])
        XCTAssertFalse(h.noctis.calendar.linked)
        XCTAssertEqual(h.noctis.channels, [])
        XCTAssertTrue(h.store.cleared)
    }

    func testWithdrawingWhileNoctisIsOutOfReachStillUnlinksAndSaysWhatIsLeft() async throws {
        let h = try await Harness(linked: true)
        h.noctis.settings = AiSettings(nickname: "Gelo", about: "Runs a company.")
        h.noctis.online = false
        await h.start()
        XCTAssertEqual(h.model.reach, .offline)

        let forgot = await h.model.withdrawSharing()

        XCTAssertFalse(forgot)
        XCTAssertFalse(h.model.linked, "the phone stops sharing all the same")
        XCTAssertFalse(h.model.sharingAllowed)
        XCTAssertEqual(h.model.toast, Say.sharingOffKept)
        XCTAssertEqual(h.noctis.settings.nickname, "Gelo", "NOCTIS could not be asked, so it still has it")
    }

    func testWithdrawingWithoutAnyLinkJustTakesTheAgreementBack() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        XCTAssertTrue(h.model.sharingAllowed)
        let forgot = await h.model.withdrawSharing()
        XCTAssertTrue(forgot, "there was nothing at NOCTIS to forget")
        XCTAssertFalse(h.model.sharingAllowed)
        XCTAssertEqual(h.model.toast, Say.sharingOff)
    }

    func testNoctisBeingOutOfReachDoesNotHoldDeletionUp() async throws {
        let h = try await Harness(linked: true)
        h.noctis.online = false
        await h.start()
        XCTAssertEqual(h.model.reach, .offline)
        let began = ContinuousClock.now
        let outcome = await h.model.deleteEverything()
        XCTAssertEqual(outcome, .doneButNotForgotten, "and the owner is told what is left")
        XCTAssertLessThan(ContinuousClock.now - began, .seconds(6))
        XCTAssertTrue(h.store.cleared)
    }

    // MARK: Google Calendar and Gmail

    func testConnectingAndDisconnecting() async throws {
        let h = try await Harness(linked: true)
        h.noctis.calendar = Conn(available: true, linked: true, account: "a@b.c")
        h.noctis.events = [CalendarEvent(title: "x", start: "2026-12-13 10:00", allDay: false)]
        await h.start()
        await h.until("events") { h.model.events != nil }
        let url = try await h.model.connectionLink(for: .gmail)
        XCTAssertEqual(url, URL(string: "https://connect.example.test/abc"))
        h.noctis.connectURL = nil
        let none = try await h.model.connectionLink(for: .gmail)
        XCTAssertNil(none, "already connected")
        try await h.model.disconnect(.calendar)
        XCTAssertFalse(h.model.remote?.calendar.linked ?? true)
        XCTAssertNil(h.model.events)
    }

    func testConnectingNeedsALink() async throws {
        let h = try await Harness(linked: false)
        await h.start()
        do { _ = try await h.model.connectionLink(for: .calendar); XCTFail("should throw") }
        catch let e as BridgeError { XCTAssertEqual(e, .notLinked) }
    }

    // MARK: weather

    func testNoPlaceAndNoGuessSaysSo() async throws {
        let h = try await Harness(linked: false)
        h.weather.guessResult = nil
        await h.start()
        XCTAssertEqual(h.model.weatherState, .noPlace)
        XCTAssertNil(h.model.morning)
        h.model.setPlace(Place(name: "Paphos", detail: "Cyprus", lat: 34.77, lon: 32.42))
        await h.until("ready") { h.model.weatherState == .ready }
        XCTAssertEqual(h.model.morning?.place, "Paphos")
        XCTAssertEqual(h.model.local.place?.name, "Paphos")
    }

    func testForecastFailureIsSaidAndKeepsTheLastOne() async throws {
        let h = try await Harness(linked: false)
        h.weather.fails = true
        await h.start()
        XCTAssertEqual(h.model.weatherState, .unavailable)
        h.weather.fails = false
        h.model.connectionChanged(online: true)
        await h.until("ready") { h.model.weatherState == .ready }
        h.weather.fails = true
        h.model.refresh(force: true)
        await h.until("settled") { !h.model.isRefreshing }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(h.model.weatherState, .ready, "the last forecast stays")
        XCTAssertNotNil(h.model.morning)
    }

    func testAForecastForAPlaceThatWasLeftIsDropped() async throws {
        let h = try await Harness(linked: false)
        h.weather.delay = .milliseconds(150)
        h.model.start()
        try await Task.sleep(for: .milliseconds(30))
        h.model.setPlace(Place(name: "Paphos", detail: "", lat: 1, lon: 1))
        h.weather.delay = .zero
        await h.until("paphos") { h.model.morning?.place == "Paphos" }
        try await Task.sleep(for: .milliseconds(250))
        XCTAssertEqual(h.model.morning?.place, "Paphos")
    }

    // MARK: toasts

    func testAToastFadesByItself() async throws {
        let h = try await Harness(linked: false)
        h.model.start()
        h.model.say("Hello")
        XCTAssertEqual(h.model.toast, "Hello")
        let count = h.model.toastCount
        await h.until("fade") { h.model.toast == nil }
        h.model.say("Again")
        XCTAssertEqual(h.model.toastCount, count + 1)
    }
}

extension Harness {
    /// For tests that build their own model.
    static func until(_ model: AppModel, _ what: String = "", file: StaticString = #filePath, line: UInt = #line, _ condition: @MainActor () -> Bool) async {
        let end = ContinuousClock.now.advanced(by: .seconds(3))
        while !condition() {
            if ContinuousClock.now > end { XCTFail("timed out waiting for \(what)", file: file, line: line); return }
            try? await Task.sleep(for: .milliseconds(3))
        }
    }
}
