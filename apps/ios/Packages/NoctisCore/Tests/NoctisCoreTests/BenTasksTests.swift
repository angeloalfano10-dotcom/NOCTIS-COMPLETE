import Foundation
import XCTest
@testable import NoctisCore

final class BenTasksTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, year: Int = 2026, month: Int = 12, calendar: Calendar? = nil) -> Date {
        (calendar ?? utc).date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Task 11: Visual identity & RGB565

    func testVisualIdentityRGB565AndEyeProportions() {
        let night = VisualIdentity.RGB24(hex: VisualIdentity.Colors.nightCanvas)
        XCTAssertEqual(night.rgb565, 0x0841)
        let amber = VisualIdentity.RGB24(hex: VisualIdentity.Colors.lampAmber)
        XCTAssertEqual(amber.rgb565, 0xFD8D)
        let night3AM = VisualIdentity.RGB24(hex: VisualIdentity.Colors.night3AMBackground)
        XCTAssertGreaterThan(amber.contrast(against: night3AM), 10.0)

        let panel = VisualIdentity.Eyes.panel480Reference()
        XCTAssertEqual(panel.containerWidth, 480)
        XCTAssertEqual(panel.eyeHeight / panel.eyeWidth, VisualIdentity.Eyes.heightToWidth, accuracy: 1e-6)
        XCTAssertEqual(panel.gap / panel.eyeWidth, VisualIdentity.Eyes.gapToWidth, accuracy: 1e-6)

        let web = VisualIdentity.Eyes.webScaledTo480Comparison()
        XCTAssertGreaterThan(web.heightToWidthRatio, panel.heightToWidthRatio)
        XCTAssertLessThan(web.gapToWidthRatio, panel.gapToWidthRatio)
    }

    // MARK: - Task 06: Credible sleep estimates & FF missing handling

    func testSilentNoisyPartialAndAllMissingFixtures() {
        let start = date(14, 23, 0)
        let silent = SleepNightFixtures.silent(start: start).night
        let noisy = SleepNightFixtures.noisy(start: start).night
        let partial = SleepNightFixtures.partial(start: start).night
        let missing = SleepNightFixtures.allMissing(start: start).night

        XCTAssertEqual(silent.observedQuietTime, 8 * 3600)
        XCTAssertEqual(silent.disturbanceCount, 0)
        XCTAssertEqual(silent.missingDuration, 0)
        XCTAssertTrue(silent.hasSleep)

        XCTAssertEqual(noisy.observedQuietTime, 0)
        XCTAssertEqual(noisy.disturbanceCount, 960 * 3)
        XCTAssertEqual(noisy.missingDuration, 0)
        XCTAssertFalse(noisy.hasSleep)

        // Partial: 4h quiet + 4h FF. Missing samples MUST NOT raise quiet time.
        XCTAssertEqual(partial.observedQuietTime, 4 * 3600)
        XCTAssertEqual(partial.missingDuration, 4 * 3600)
        XCTAssertEqual(partial.missingPeriods.count, 1)
        XCTAssertEqual(partial.roomRuns.map(\.state), [.quiet, .missing])

        // All-missing: 8h FF -> 0 observed quiet, 0 asleep, 8h missing.
        XCTAssertEqual(missing.observedSlotCount, 0)
        XCTAssertEqual(missing.observedQuietTime, 0)
        XCTAssertEqual(missing.disturbanceCount, 0)
        XCTAssertEqual(missing.missingDuration, 8 * 3600)
        XCTAssertFalse(missing.hasSleep)
        XCTAssertEqual(missing.asleep, 0)

        // The raw record holds no stages; SleepEstimate works them out.
        for night in [silent, noisy, partial, missing] {
            XCTAssertFalse(night.reportsStages)
            XCTAssertEqual(night.duration(of: .deep), 0)
            XCTAssertEqual(night.duration(of: .rem), 0)
        }
    }

    func testLegacyReportJSONDecodesCleanlyAsSoundOnly() throws {
        let legacy = """
        {"id":"11111111-1111-1111-1111-111111111111","start":780000000,"end":780028800,"epochs":[{"t":780000000,"l":2.0},{"t":780000030,"l":4.0,"m":1,"s":["snoring"]}]}
        """.data(using: .utf8)!
        let decoded = try JSONDecoder().decode(SleepNight.self, from: legacy)
        XCTAssertTrue(decoded.isSoundOnly)
        XCTAssertFalse(decoded.reportsStages)
        XCTAssertEqual(decoded.observedSlotCount, 2)
        XCTAssertEqual(decoded.observedQuietTime, 30)
        XCTAssertEqual(decoded.disturbanceCount, 1)
        XCTAssertGreaterThan(decoded.missingDuration, 7 * 3600)
        XCTAssertEqual(decoded.minutes(of: .snoring), 1)
    }

    // MARK: - Task 02: Six Tonight states & VoiceOver distinction

    func testTonightSixStatesAndVoiceOverDistinction() {
        let evening = date(14, 21, 30)
        let morning = date(15, 7, 30)
        let alarm = DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30)
        let nextRing = alarm.next(after: evening, calendar: utc)!
        let latest = SleepNightFixtures.quietNight(start: date(13, 23, 0), quietHours: 7)

        let sEvening = TonightPresentation.build(
            now: evening, linked: true, reach: .online, boardOffline: false, bedside: true,
            isTracking: false, trackingStarted: nil, nextAlarm: (alarm, nextRing), alarmsLoaded: true,
            confirmedAt: evening.addingTimeInterval(-120), hasPendingChanges: false, latestNight: latest, calendar: utc)
        XCTAssertEqual(sEvening.kind, .evening)
        XCTAssertEqual(sEvening.primaryAction, .startSleep)
        XCTAssertNotNil(sEvening.lastConfirmedText)

        let sMorning = TonightPresentation.build(
            now: morning, linked: true, reach: .online, boardOffline: false, bedside: true,
            isTracking: false, trackingStarted: nil, nextAlarm: (alarm, alarm.next(after: morning, calendar: utc)!),
            alarmsLoaded: true, confirmedAt: morning.addingTimeInterval(-60), hasPendingChanges: false,
            latestNight: latest, calendar: utc)
        XCTAssertEqual(sMorning.kind, .morning)
        XCTAssertEqual(sMorning.primaryAction, .reviewLastNight)

        let sTracking = TonightPresentation.build(
            now: evening, linked: true, reach: .online, boardOffline: false, bedside: true,
            isTracking: true, trackingStarted: evening.addingTimeInterval(-1800), nextAlarm: (alarm, nextRing),
            alarmsLoaded: true, confirmedAt: evening.addingTimeInterval(-60), hasPendingChanges: false,
            latestNight: latest, calendar: utc)
        XCTAssertEqual(sTracking.kind, .activeTracking)
        XCTAssertEqual(sTracking.primaryAction, .returnToSleepMode)

        let sNoAlarm = TonightPresentation.build(
            now: evening, linked: true, reach: .online, boardOffline: false, bedside: true,
            isTracking: false, trackingStarted: nil, nextAlarm: nil, alarmsLoaded: true,
            confirmedAt: evening.addingTimeInterval(-60), hasPendingChanges: false, latestNight: latest, calendar: utc)
        XCTAssertEqual(sNoAlarm.kind, .noAlarm)
        XCTAssertEqual(sNoAlarm.primaryAction, .setAlarm)

        let sStale = TonightPresentation.build(
            now: evening, linked: true, reach: .online, boardOffline: false, bedside: true,
            isTracking: false, trackingStarted: nil, nextAlarm: (alarm, nextRing), alarmsLoaded: true,
            confirmedAt: evening.addingTimeInterval(-45 * 60), hasPendingChanges: false, latestNight: latest, calendar: utc)
        XCTAssertEqual(sStale.kind, .stale)
        XCTAssertEqual(sStale.primaryAction, .refreshDevice)
        XCTAssertNotNil(sStale.lastConfirmedText)

        let sDisconnected = TonightPresentation.build(
            now: evening, linked: true, reach: .offline, boardOffline: true, bedside: true,
            isTracking: false, trackingStarted: nil, nextAlarm: nil, alarmsLoaded: false,
            confirmedAt: evening.addingTimeInterval(-120), hasPendingChanges: false, latestNight: latest, calendar: utc)
        XCTAssertEqual(sDisconnected.kind, .disconnected)
        XCTAssertNotNil(sDisconnected.deviceStartGuide)
        XCTAssertNotNil(sDisconnected.lastConfirmedText)

        // VoiceOver clearly distinguishes an offline device from an online device with no alarm.
        XCTAssertTrue(sDisconnected.accessibilityOverview.localizedCaseInsensitiveContains("offline"))
        XCTAssertTrue(sNoAlarm.accessibilityOverview.localizedCaseInsensitiveContains("online"))
        XCTAssertTrue(sNoAlarm.accessibilityOverview.localizedCaseInsensitiveContains("no alarm"))
        XCTAssertEqual(BedtimeSuggestionFixture.sample.expectedWakeText, "07:15")
        XCTAssertEqual(BedtimeSuggestionFixture.sample.expectedBedtimeText, "23:15")
    }

    // MARK: - Task 12: Visual Alarm Editor, timeline, capabilities, revision conflict

    func testAlarmTimelineMidnightRolloverDisabledSunriseAndSerialization() throws {
        var alarm = DeviceAlarm(id: "mid", hour: 0, minute: 15, days: [], window: 30, on: true, date: "20261215", omit: "20261215", tone: 2, sunrise: 20)
        let json = alarm.json
        XCTAssertEqual(json["date"].string, "20261215")
        XCTAssertEqual(json["omit"].string, "20261215")
        // The zone is not on the wire: the app fills it in from the board's `boardZone` after decoding.
        XCTAssertEqual(DeviceAlarm(json: json), alarm)
        alarm.zone = "UTC"

        let now = date(14, 22, 0)
        let timeline = AlarmTimeline.build(for: alarm, after: now, calendar: utc)
        XCTAssertTrue(timeline.crossesMidnight)
        XCTAssertEqual(timeline.earliestFraction, 0.0, accuracy: 1e-6)
        XCTAssertNil(timeline.sunriseFraction, "NOCTIS wakes with sound and vibration, not light")
        let lit = AlarmTimeline.build(ringAt: date(15, 0, 15), windowMinutes: 30, sunriseMinutes: 20, calendar: utc)
        XCTAssertEqual(try XCTUnwrap(lit.sunriseFraction), 10.0 / 30.0, accuracy: 1e-6)
        XCTAssertEqual(timeline.latestFraction, 1.0, accuracy: 1e-6)

        // Disabled sunrise
        let noSunrise = AlarmTimeline.build(ringAt: date(15, 7, 0), windowMinutes: 20, sunriseMinutes: 0, calendar: utc)
        XCTAssertNil(noSunrise.plannedSunrise)
        XCTAssertNil(noSunrise.sunriseFraction)
        XCTAssertFalse(noSunrise.crossesMidnight)

        // Full 8-alarm list limit
        XCTAssertEqual(DeviceAlarm.limit, 8)
        let caps = RemoteState(json: ["board": "NOCTIS", "capabilities": ["volume": false, "preview": false]]).capabilities
        XCTAssertFalse(caps.supportsVolume)
        XCTAssertFalse(caps.supportsLivePreview)
    }

    @MainActor
    func testAlarmSaveRevisionConflictRefreshesAndMatchesReturnedState() async throws {
        let h = try await Harness(linked: true)
        h.noctis.enforceRevision = true
        h.noctis.revision = 1
        h.noctis.alarms = [DeviceAlarm(id: "a1", hour: 7, minute: 0)]
        await h.start()
        XCTAssertEqual(h.model.remote?.revision, 1)

        // Simulate concurrent update on board bumping revision to 2
        let boardEdited = [DeviceAlarm(id: "a1", hour: 7, minute: 30)]
        h.noctis.alarms = boardEdited
        h.noctis.revision = 2

        let userEdit = [DeviceAlarm(id: "a1", hour: 6, minute: 45)]
        let conflict = await h.model.saveAlarmsWithOutcome(userEdit)
        guard case .conflict(let latest, let rev, _) = conflict else {
            return XCTFail("Expected conflict, got \(conflict)")
        }
        XCTAssertEqual(latest, boardEdited)
        XCTAssertEqual(rev, 2)
        XCTAssertEqual(h.model.alarms, boardEdited)

        // Retry with refreshed revision succeeds and view matches returned state
        let saved = await h.model.saveAlarmsWithOutcome(userEdit)
        guard case .saved(let confirmed) = saved else {
            return XCTFail("Expected save to succeed after refresh, got \(saved)")
        }
        XCTAssertEqual(confirmed, userEdit)
        XCTAssertEqual(h.model.alarms, userEdit)

        // Simulate stale/offline save failure preserves returned state and flags stale connection
        h.noctis.online = false
        let failed = await h.model.saveAlarmsWithOutcome([DeviceAlarm(id: "a1", hour: 8, minute: 0)])
        guard case .failed(_, let staleConnection) = failed else {
            return XCTFail("Expected failed outcome when offline, got \(failed)")
        }
        XCTAssertTrue(staleConnection)
        XCTAssertEqual(h.model.alarms, userEdit)

        // Full 8-alarm list fits; 9th is refused
        h.noctis.online = true
        let eight = (0..<8).map { DeviceAlarm(id: "id\($0)", hour: 6 + $0 / 2, minute: ($0 % 2) * 30) }
        let savedEight = await h.model.saveAlarmsWithOutcome(eight)
        guard case .saved(let confirmedEight) = savedEight else { return XCTFail("Expected 8 alarms to save") }
        XCTAssertEqual(confirmedEight.count, 8)
        let nine = eight + [DeviceAlarm(id: "id8", hour: 10, minute: 0)]
        let rejectedNine = await h.model.saveAlarmsWithOutcome(nine)
        guard case .failed = rejectedNine else { return XCTFail("Expected 9th alarm to be rejected") }
    }

    // MARK: - Task 16: Widget snapshot, Shortcut refusal, optional Health

    @MainActor
    func testWidgetStatesShortcutRefusalAndHealthDenial() async throws {
        let now = date(14, 21, 0)
        let ringAt = date(15, 7, 0)

        // 1. No alarm
        let noAlarmSnap = NextAlarmSnapshot(linked: true, nextRingAt: nil, confirmedAt: now, offlineAtLastCheck: false)
        if case .noAlarm(let confirmed, let offline, let stale) = noAlarmSnap.displayState(at: now, localTimeZone: utc.timeZone) {
            XCTAssertEqual(confirmed, now)
            XCTAssertFalse(offline)
            XCTAssertFalse(stale)
        } else { XCTFail("Expected noAlarm") }

        // 2. Stale (> 1h old)
        let staleSnap = NextAlarmSnapshot(linked: true, nextRingAt: ringAt, alarmTimeZoneID: "UTC", confirmedAt: now.addingTimeInterval(-7200), offlineAtLastCheck: false)
        if case .scheduled(_, _, _, _, _, _, _, let stale) = staleSnap.displayState(at: now, localTimeZone: utc.timeZone) {
            XCTAssertTrue(stale)
        } else { XCTFail("Expected stale") }

        // 3. Offline
        let offlineSnap = NextAlarmSnapshot(linked: true, nextRingAt: ringAt, alarmTimeZoneID: "UTC", confirmedAt: now, offlineAtLastCheck: true)
        if case .scheduled(_, _, _, _, _, _, let offline, _) = offlineSnap.displayState(at: now, localTimeZone: utc.timeZone) {
            XCTAssertTrue(offline)
        } else { XCTFail("Expected offline") }

        // 4. Time-zone change (board UTC vs phone America/New_York)
        let nyTZ = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let tzSnap = NextAlarmSnapshot(linked: true, nextRingAt: ringAt, alarmTimeZoneID: "UTC", confirmedAt: now, offlineAtLastCheck: false)
        if case .scheduled(_, let localTime, let boardTime, _, let tzChanged, _, _, _) = tzSnap.displayState(at: now, localTimeZone: nyTZ) {
            XCTAssertTrue(tzChanged)
            XCTAssertEqual(localTime, "02:00")
            XCTAssertTrue(boardTime?.contains("07:00") == true)
        } else { XCTFail("Expected timeZoneChanged") }

        // Shortcut simulated refusal + disconnected
        let refused = await ShortcutActionRunner.startSleep(
            linked: true, sharingAllowed: true, reach: .online, boardOffline: false, bedsideSupported: true
        ) { throw BridgeError.refused("Board is busy ringing.") }
        XCTAssertEqual(refused, .failure(.refused("Board is busy ringing.")))

        let disconnected = await ShortcutActionRunner.startSleep(
            linked: true, sharingAllowed: true, reach: .offline, boardOffline: true, bedsideSupported: true
        ) {}
        XCTAssertEqual(disconnected, .failure(.disconnected))

        // Health denied does not disrupt alarm editing
        let h = try await Harness(linked: true)
        h.noctis.alarms = []
        await h.start()
        await h.model.loadExternalSleep(for: SleepNightFixtures.silent(start: date(13, 23, 0)).night)
        XCTAssertNil(h.model.externalSleepSummary)
        let ok = await h.model.saveAlarms([DeviceAlarm(id: "ok", hour: 7, minute: 30)])
        XCTAssertTrue(ok)
        let snap = h.model.nextAlarmSnapshot()
        XCTAssertTrue(snap.linked)
        XCTAssertNotNil(snap.nextRingAt)
        XCTAssertNotNil(snap.confirmedAt)
    }

    // MARK: - Task 18: Weekly sleep review

    func testWeeklySleepReviewSixAndEightHoursEmptyMidnightTimezoneAndDuplicates() throws {
        // 6 h + 8 h valid nights -> 7 h average across 2 nights, limited-data comparison (< 3 nights)
        let partial = SampleSleep.partialWeek(endingOn: date(14, 10, 0), calendar: utc)
        let partialReview = WeeklySleepReview.build(from: partial, endingOn: date(14, 10, 0), calendar: utc)
        XCTAssertEqual(partialReview.validNightsCount, 2)
        XCTAssertEqual(partialReview.missingNightsCount, 5)
        XCTAssertEqual(try XCTUnwrap(partialReview.averageEstimatedDuration), 7 * 3600, accuracy: 1)
        if case .limitedData = partialReview.comparison {} else { XCTFail("Expected limited-data comparison for 2 nights") }

        // Empty week
        let emptyReview = WeeklySleepReview.build(from: [], endingOn: date(14, 10, 0), calendar: utc)
        XCTAssertEqual(emptyReview.validNightsCount, 0)
        XCTAssertNil(emptyReview.averageEstimatedDuration)
        if case .limitedData = emptyReview.comparison {} else { XCTFail("Expected limited-data for empty week") }

        // Midnight crossings + duplicate imports + all-missing excluded
        let n1 = SleepNightFixtures.quietNight(start: date(13, 23, 30), quietHours: 6) // wakes Dec 14 05:30
        let n2 = SleepNightFixtures.quietNight(start: date(15, 0, 15), quietHours: 8)  // wakes Dec 15 08:15
        let duplicateN2 = SleepNight(id: UUID(), start: n2.start, end: n2.end, epochs: n2.epochs)
        let allMissing = SleepNightFixtures.allMissing(start: date(11, 23, 0)).night
        let dedupReview = WeeklySleepReview.build(from: [n1, n2, duplicateN2, allMissing], endingOn: date(15, 10, 0), calendar: utc)
        XCTAssertEqual(dedupReview.validNightsCount, 2)
        XCTAssertEqual(try XCTUnwrap(dedupReview.averageEstimatedDuration), 7 * 3600, accuracy: 1)
        XCTAssertNotNil(dedupReview.bedtimeConsistencyMinutes)

        // Time-zone change across DST/travel: same wake instants grouped in New York timezone
        var ny = Calendar(identifier: .gregorian)
        ny.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let tzReview = WeeklySleepReview.build(from: [n1, n2], endingOn: date(15, 10, 0, calendar: ny), calendar: ny)
        XCTAssertEqual(tzReview.validNightsCount, 2)
    }
}
