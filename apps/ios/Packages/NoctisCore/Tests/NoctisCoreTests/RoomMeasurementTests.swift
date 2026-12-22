import Foundation
import XCTest
@testable import NoctisCore

/// Synthetic fixtures only. No phone microphone, HealthKit records, audio clips or real accounts.
final class RoomMeasurementTests: XCTestCase {
    private let t = Date(timeIntervalSince1970: 1_800_000_000)

    private func night(_ bytes: [UInt8], startingAt start: Date? = nil) -> SleepNight {
        SleepNightFixtures.decode(bytes: Data(bytes), start: start ?? t)
    }

    func testEveryWireValueIncludingMissingAndThreshold() {
        let values = Array(UInt8.min...UInt8.max)
        let report = night(values)
        let states = report.slotStates
        XCTAssertEqual(states.count, 256)
        for (i, value) in values.enumerated() {
            let expected: RoomSampleState = value == 0xff ? .missing :
                (value & 0x0f == 0 && value >> 4 < 5 ? .quiet : .disturbed)
            XCTAssertEqual(states[i], expected, "Unexpected classification for \(value)")
        }
        XCTAssertEqual(report.quietSlotCount, 5)
        XCTAssertEqual(report.missingSlotCount, 1)
        XCTAssertEqual(report.coveragePercent, 99, "Don't round a partial report to full coverage")
        XCTAssertEqual(report.observedDuration + report.missingDuration, report.inBed)
    }

    func testGapsSplitLouderPeriodsAndQuietStretches() {
        let report = night([0x00, 0x40, 0xff, 0x00, 0x01, 0x50, 0x53, 0xff, 0xfe, 0x00])
        XCTAssertEqual(report.longestQuietStretch, 60)
        XCTAssertEqual(report.observedQuietTime, 120)
        XCTAssertEqual(report.missingDuration, 60)
        XCTAssertEqual(report.soundPeriodCount, 2)
        XCTAssertEqual(report.coveragePercent, 80)
        XCTAssertFalse(report.hasObservedData)
        XCTAssertFalse(report.isValidForReview)
    }

    func testNoReadingsAreNotEquivalentToAQuietRoom() {
        let allMissing = night(Array(repeating: 0xff, count: 1920))
        let allQuiet = night(Array(repeating: 0x00, count: 1920))
        XCTAssertEqual(allMissing.coverage, 0)
        XCTAssertEqual(allMissing.missingDuration, 16 * 3600)
        XCTAssertEqual(allMissing.longestQuietStretch, 0)
        XCTAssertFalse(allMissing.isValidForReview)
        XCTAssertEqual(allQuiet.coverage, 1)
        XCTAssertEqual(allQuiet.longestQuietStretch, 16 * 3600)
        XCTAssertTrue(allQuiet.isValidForReview)
        for stage in SleepStage.allCases {
            XCTAssertEqual(allQuiet.duration(of: stage), 0, "The raw record holds no stages: SleepEstimate works them out")
        }
    }

    func testPartialFinalIntervalOutliersAndReplays() {
        let readings = [
            SleepEpoch(start: t.addingTimeInterval(-1), movements: 5),
            SleepEpoch(start: t),
            SleepEpoch(start: t, movements: 2),
            SleepEpoch(start: t, movements: 2),
            SleepEpoch(start: t.addingTimeInterval(30), level: -1),
            SleepEpoch(start: t.addingTimeInterval(30), level: .nan),
            SleepEpoch(start: t.addingTimeInterval(30), movements: -1),
            SleepEpoch(start: t.addingTimeInterval(60)),
            SleepEpoch(start: t.addingTimeInterval(71), movements: 5),
            SleepEpoch(start: .distantFuture),
        ]
        let report = SleepNight(start: t, end: t.addingTimeInterval(71), epochs: readings)
        XCTAssertEqual(report.slotStates, [.disturbed, .missing, .quiet])
        XCTAssertEqual(report.observedQuietTime, 11)
        XCTAssertEqual(report.longestQuietStretch, 11)
        XCTAssertEqual(report.observedDuration, 41)
        XCTAssertEqual(report.missingDuration, 30)
        XCTAssertEqual(report.disturbanceCount, 2)
        XCTAssertEqual(report.roomRuns.last?.end, report.end)
        XCTAssertEqual(report.roomReadings.count, 2)
    }

    func testInvalidDurationCannotCreateAnUnboundedAllocation() {
        for end in [t, t.addingTimeInterval(-30), t.addingTimeInterval(16 * 3600 + 1), .distantFuture] {
            let report = SleepNight(start: t, end: end, epochs: [SleepEpoch(start: t)])
            XCTAssertTrue(report.slotStates.isEmpty)
            XCTAssertTrue(report.roomRuns.isEmpty)
            XCTAssertEqual(report.observedDuration, 0)
            XCTAssertFalse(report.isValidForReview)
        }
    }

    func testMissingJSONLevelIsNotAZeroReading() throws {
        let data = Data(#"{"t":0}"#.utf8)
        let epoch = try JSONDecoder().decode(SleepEpoch.self, from: data)
        let report = SleepNight(start: epoch.start, end: epoch.start.addingTimeInterval(30), epochs: [epoch])
        XCTAssertEqual(report.slotStates, [.missing])
    }

    func testSummaryAndReviewBoundariesDependOnUsableWindows() {
        let quiet: UInt8 = 0
        XCTAssertFalse(night(Array(repeating: quiet, count: 19)).hasObservedData)
        XCTAssertTrue(night(Array(repeating: quiet, count: 20)).hasObservedData)
        XCTAssertFalse(night(Array(repeating: quiet, count: 59)).isValidForReview)
        let halfHour = Array(repeating: quiet, count: 60)
        XCTAssertTrue(night(halfHour + Array(repeating: 0xff, count: 15)).isValidForReview)
        XCTAssertFalse(night(halfHour + Array(repeating: 0xff, count: 16)).isValidForReview)
        let justUnder = night(Array(repeating: quiet, count: 799) + Array(repeating: 0xff, count: 201))
        XCTAssertEqual(justUnder.coveragePercent, 79)
        XCTAssertFalse(justUnder.isValidForReview)
        XCTAssertFalse(SleepNightFixtures.partial(start: t).night.isValidForReview)
    }

    func testNoisyNightsStayInAverageAndDailySelectionDoesNotFavourQuiet() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let day = calendar.startOfDay(for: t)
        let noisy = SleepNightFixtures.noisy(start: day).night
        let shortQuiet = SleepNightFixtures.quietNight(start: day.addingTimeInterval(3600), quietHours: 1)
        let previous = SleepNightFixtures.silent(start: day.addingTimeInterval(-86400)).night
        let sparse = SleepNightFixtures.partial(start: day.addingTimeInterval(-2 * 86400)).night
        let summary = WeeklySleepReview.build(from: [shortQuiet, noisy, previous, sparse],
                                              endingOn: day, calendar: calendar)
        XCTAssertEqual(summary.validNightsCount, 2)
        XCTAssertEqual(summary.averageEstimatedDuration, 4 * 3600)
        XCTAssertEqual(summary.days.last?.night?.id, noisy.id)
        XCTAssertEqual(summary.totalSoundPeriods, 1)
        XCTAssertEqual(summary.bedtimeConsistencyMinutes, 0)
    }

    func testStartConsistencyUsesStartTimeNotFirstQuietPeriod() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let a = night(Array(repeating: 0, count: 120))
        let b = night(Array(repeating: 0x50, count: 30) + Array(repeating: 0, count: 90),
                      startingAt: t.addingTimeInterval(86400))
        XCTAssertEqual(SleepTrend.bedtimeSpread([a,b], calendar: calendar), 0)
    }

    func testHealthIntervalsAreClippedMergedAndNeverInventTimeBetweenGaps() {
        let intervals = [(-30, 20), (80, 160), (30, 55), (35, 50), (10, 20), (30, 55), (55, 60)]
            .map { DateInterval(start: t.addingTimeInterval(Double($0.0)), end: t.addingTimeInterval(Double($0.1))) }
        XCTAssertEqual(ExternalSleepSummary.coveredDuration(intervals, from: t, to: t.addingTimeInterval(100)), 70)
        XCTAssertEqual(ExternalSleepSummary.coveredDuration([], from: t, to: t.addingTimeInterval(100)), 0)
        XCTAssertEqual(ExternalSleepSummary.coveredDuration(intervals, from: t, to: t), 0)
    }
}
