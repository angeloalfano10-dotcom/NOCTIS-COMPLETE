import XCTest
@testable import NoctisCore

/// The same checks as `Tools/preview/stages.test.js`, so the two do the same sums.
final class SleepStagesTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func share(_ stages: [SleepStage?], _ stage: SleepStage, _ a: Double, _ b: Double) -> Int {
        let n = Double(stages.count)
        return stages[Int(n * a)..<Int(n * b)].filter { $0 == stage }.count
    }

    func testAUsualNightHasBelievableAmountsOfEachStage() {
        for k in 1..<9 {
            let e = SleepStages.estimate(SampleSleep.heard(seed: UInt32(k)).slots), t = e.asleep
            XCTAssertTrue((380...450).contains(t), "night \(k) asleep \(t)")
            XCTAssertTrue((0.1...0.3).contains(e.minutes(.deep) / t), "night \(k) deep \(e.minutes)")
            XCTAssertTrue((0.12...0.32).contains(e.minutes(.rem) / t), "night \(k) REM \(e.minutes)")
            XCTAssertTrue((4...6).contains(e.cycles.count), "night \(k) cycles \(e.cycles.count)")
            XCTAssertEqual(e.confidence, .medium)
        }
    }

    func testDeepSleepComesEarlyAndREMLate() {
        let s = SleepStages.estimate(SampleSleep.heard(seed: 3).slots).stages
        XCTAssertGreaterThan(share(s, .deep, 0, 0.5), share(s, .deep, 0.5, 1) * 2)
        XCTAssertGreaterThan(share(s, .rem, 0.5, 1), share(s, .rem, 0, 0.5))
    }

    func testREMAndDeepNeverTouch() {
        for k in 1..<20 {
            let s = SleepStages.estimate(SampleSleep.heard(seed: UInt32(k), busy: 2).slots).stages
            for (a, b) in zip(s, s.dropFirst()) {
                XCTAssertFalse(a == .rem && b == .deep || a == .deep && b == .rem, "night \(k)")
            }
        }
    }

    func testALongNoiseIsWaking() {
        let e = SleepStages.estimate(SampleSleep.heard(seed: 5, noises: [(3.9, 12)]).slots)
        XCTAssertGreaterThan(e.stages[470..<488].filter { $0 == .awake }.count, 12)
        XCTAssertGreaterThanOrEqual(e.wakes, 1)
    }

    func testMissingTimeIsNeverSleep() {
        let slots = SampleSleep.heard(seed: 2).slots.enumerated().map { $0 > 400 && $0 < 700 ? nil : $1 }
        let e = SleepStages.estimate(slots)
        XCTAssertTrue(e.stages[401..<700].allSatisfy { $0 == nil })
        XCTAssertEqual(e.confidence, .low)
        XCTAssertEqual(SleepStages.estimate([SleepStages.Slot?](repeating: nil, count: 900)).asleep, 0)
        XCTAssertEqual(SleepStages.estimate([]).asleep, 0)
    }

    func testALoudRoomIsNotCalledSleep() {
        let e = SleepStages.estimate([SleepStages.Slot?](repeating: .init(level: 16, bursts: 3), count: 900))
        XCTAssertEqual(e.asleep, 0)
        XCTAssertFalse(e.isReadable)
    }

    func testYourOwnCycleLengthIsLearnedSlowly() {
        let c = SleepStages.learn((1...7).map { SleepStages.estimate(SampleSleep.heard(seed: UInt32($0), cycle: 104).slots) })
        XCTAssertTrue((90...110).contains(c), "\(c)")
        XCTAssertEqual(SleepStages.learn([]), 90)
    }

    func testTheWakeTimeIsTheEndOfACycleNeverAfterTheAlarm() {
        let bed = Date(timeIntervalSince1970: 0), alarm = bed.addingTimeInterval(475 * 60)
        let found = SleepStages.wake(bed: bed, alarm: alarm, window: 30)
        XCTAssertEqual(found?.at, bed.addingTimeInterval(465 * 60))
        XCTAssertEqual(found?.cycles, 5)
        XCTAssertNil(SleepStages.wake(bed: bed, alarm: bed.addingTimeInterval(455 * 60), window: 20))
    }

    // MARK: Words

    func testTheMonthReadsAndSpeaksPlainly() throws {
        let day = Date(timeIntervalSince1970: 1_790_000_000)
        let insights = SleepInsights.build(SampleSleep.month(endingOn: day, calendar: utc))
        XCTAssertEqual(insights.nights.count, 28)
        let last = try XCTUnwrap(insights.last)
        let r = insights.reading(of: last)
        XCTAssertEqual(r.rows.map(\.title), ["Time asleep", "Time to fall asleep", "Woke up", "Deep sleep"])
        XCTAssertTrue(r.rows.allSatisfy { $0.verdict != nil })
        XCTAssertTrue(r.summary.hasPrefix("By our estimate, you slept "), r.summary)
        XCTAssertNotNil(insights.weekWords(endingOn: day, calendar: utc))
        XCTAssertEqual(insights.easyWakes(calendar: utc).count, 3)
        let tips = insights.tips(alarm: 450, calendar: utc) { "\($0 / 60):\($0 % 60)" }
        XCTAssertFalse(tips.isEmpty)
        for case .alarm(let minutes)? in tips.map(\.action) { XCTAssertTrue((375...450).contains(minutes)) }
    }

    func testAFirstNightIsNotComparedWithAnything() throws {
        let one = SampleSleep.month(endingOn: Date(timeIntervalSince1970: 1_790_000_000), calendar: utc).suffix(1)
        let insights = SleepInsights.build(Array(one))
        let r = insights.reading(of: try XCTUnwrap(insights.last))
        XCTAssertTrue(r.rows.allSatisfy { $0.verdict == nil })
        XCTAssertFalse(r.summary.contains("usual"))
        XCTAssertNil(insights.usual(.deep))
        XCTAssertEqual(SleepInsights.build([]), .empty)
    }

    // MARK: Nights with holes in them

    /// Seven whole nights and then this one.
    private func after(_ slots: [SleepStages.Slot?]) -> (insights: SleepInsights, night: ReadNight) {
        let start = Date(timeIntervalSince1970: 1_790_000_000)
        let nights = (0..<8).map { k in
            let heard = k == 7 ? slots : SampleSleep.heard(seed: UInt32(k + 1)).slots
            let bed = start.addingTimeInterval(Double(k) * 86_400)
            return SleepNight(start: bed, end: bed.addingTimeInterval(Double(heard.count) * SleepEpoch.seconds),
                              epochs: heard.enumerated().compactMap { i, s in
                                  s.map { SleepEpoch(start: bed.addingTimeInterval(Double(i) * SleepEpoch.seconds), level: $0.level, movements: $0.bursts) }
                              })
        }
        let insights = SleepInsights.build(nights)
        return (insights, insights.nights[7])
    }

    func testAPartlyRecordedNightIsNotJudged() {
        let (insights, night) = after(SampleSleep.heard(seed: 2).slots.enumerated().map { (300..<620).contains($0) ? nil : $1 })
        XCTAssertTrue(night.estimate.isReadable)
        XCTAssertFalse(night.estimate.isWhole)
        let r = insights.reading(of: night)
        XCTAssertEqual(r.headline, "Part of a night")
        XCTAssertTrue(r.summary.hasPrefix("NOCTIS recorded 4 h 50 min of your 7 h 30 min in bed."), r.summary)
        XCTAssertTrue(r.rows.allSatisfy { $0.verdict == nil && $0.mark == .usual })
        XCTAssertFalse(r.summary.contains("usual"))
        // The same person's whole nights are.
        XCTAssertTrue(insights.reading(of: insights.nights[6]).rows.allSatisfy { $0.verdict != nil })
    }

    func testTheTimeToFallAsleepIsUnknownWhenItsReadingsAreMissing() {
        let (insights, night) = after(SampleSleep.heard(seed: 4, latency: 30).slots.enumerated().map { $0 < 50 ? nil : $1 })
        XCTAssertTrue(night.estimate.isWhole)
        XCTAssertNotNil(night.estimate.latency)
        XCTAssertNil(night.estimate.timeToSleep)
        XCTAssertEqual(insights.reading(of: night).rows.map(\.title), ["Time asleep", "Woke up", "Deep sleep"])
        XCTAssertFalse(insights.tips(alarm: nil, calendar: utc) { "\($0)" }.contains { $0.id == "wind" })
        let heard = SleepStages.estimate(SampleSleep.heard(seed: 4, latency: 30).slots)
        XCTAssertEqual(heard.timeToSleep, heard.latency)
    }

    // MARK: The week

    func testTheWeekGoesByDatesAndLeavesMissingDaysEmpty() throws {
        let day = Date(timeIntervalSince1970: 1_790_000_000), today = utc.startOfDay(for: day)
        let all = SampleSleep.month(endingOn: day, calendar: utc)
        func back(_ n: Int) -> SleepNight { all[27 - n] }
        let insights = SleepInsights.build([back(0), back(2), back(5), back(20)])
        let week = insights.week(endingOn: day, calendar: utc)
        XCTAssertEqual(week.count, 7)
        XCTAssertEqual(week.last?.day, today)
        XCTAssertEqual(week.map { $0.night?.id }, [nil, back(5).id, nil, nil, back(2).id, nil, back(0).id])
        // A month later none of it is this week's.
        let later = day.addingTimeInterval(30 * 86_400)
        XCTAssertTrue(insights.week(endingOn: later, calendar: utc).allSatisfy { $0.night == nil })
        XCTAssertNil(insights.weekWords(endingOn: later, calendar: utc))
        // The week before is compared with only when it was there.
        XCTAssertFalse(try XCTUnwrap(insights.weekWords(endingOn: day, calendar: utc)).contains("week before"))
        XCTAssertTrue(try XCTUnwrap(SleepInsights.build(all).weekWords(endingOn: day, calendar: utc)).contains("week before"))
    }

    // MARK: Ground

    func testDeepSleepStandsHighestAndNothingIsBroken() {
        let slots = SampleSleep.heard(seed: 1).slots, s = SleepStages.estimate(slots).stages
        let t = Terrain.night(stages: s, slots: slots, seed: 1, cols: 200, rows: 120)
        XCTAssertTrue(t.vertices.allSatisfy(\.isFinite))
        XCTAssertEqual(t.indices.max(), UInt32(200 * 120 - 1))
        func top(_ column: Int) -> Float {
            let heights: [Float] = (0..<120).map { row in t.vertices[(row * 200 + column) * Terrain.stride + 1] }
            return heights.max() ?? 0
        }
        func mean(_ stage: SleepStage) -> Float {
            let columns: [Int] = (0..<200).filter { s[$0 * s.count / 200] == stage }
            let tops: [Float] = columns.map(top)
            return tops.reduce(0, +) / Float(tops.count)
        }
        XCTAssertGreaterThan(mean(.deep), mean(.light) * 1.2)
    }

    func testTimeThatWasNotRecordedIsLowGroundNotCalmSleep() {
        let slots: [SleepStages.Slot?] = (0..<900).map { (300..<600).contains($0) ? nil : .init(level: 2, bursts: 0) }
        let stages: [SleepStage?] = slots.map { $0 == nil ? nil : .light }
        let t = Terrain.night(stages: stages, slots: slots, seed: 1, cols: 200, rows: 120)
        func top(_ columns: Range<Int>) -> Float {
            let tops: [Float] = columns.map { c in (0..<120).map { t.vertices[($0 * 200 + c) * Terrain.stride + 1] }.max() ?? 0 }
            return tops.reduce(0, +) / Float(tops.count)
        }
        XCTAssertLessThan(top(90..<110), top(20..<45) * 0.4)
        XCTAssertTrue((90..<110).allSatisfy { t.vertices[(60 * 200 + $0) * Terrain.stride + 6] == 0 }, "no snow there")
    }

    func testANightWithNothingHeardStillMakesGround() {
        let t = Terrain.night(stages: [], slots: [], cols: 40, rows: 30)
        XCTAssertTrue(t.vertices.allSatisfy(\.isFinite))
        XCTAssertNil(Terrain.alps(Data([1, 2, 3])))
    }

    func testANightPrintsAsAClosedSolid() {
        let slots = SampleSleep.heard(seed: 3).slots
        let data = [UInt8](Terrain.night(stages: SleepStages.estimate(slots).stages, slots: slots, seed: 2, cols: 40, rows: 30).stl())
        func word(_ o: Int) -> UInt32 { (0..<4).reduce(0) { $0 | UInt32(data[o + $1]) << UInt32(8 * $1) } }
        let count = Int(word(80))
        XCTAssertEqual(data.count, 84 + count * 50)
        var edges: [[UInt32]: Int] = [:]
        for t in 0..<count {
            let p = (1...3).map { k in (0..<3).map { word(84 + t * 50 + k * 12 + $0 * 4) } }
            for (a, b) in [(0, 1), (1, 2), (2, 0)] { edges[p[a] + p[b], default: 0] += 1 }
        }
        for (e, n) in edges { XCTAssertEqual(edges[Array(e[3...] + e[..<3])], n, "A hole in the surface") }
    }
}
