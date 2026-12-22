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
        XCTAssertTrue(r.summary.hasPrefix("You slept "), r.summary)
        XCTAssertNotNil(insights.weekWords)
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

    // MARK: Ground

    func testDeepSleepStandsHighestAndNothingIsBroken() {
        let slots = SampleSleep.heard(seed: 1).slots, s = SleepStages.estimate(slots).stages
        let t = Terrain.night(stages: s, slots: slots, seed: 1, cols: 200, rows: 120)
        XCTAssertTrue(t.vertices.allSatisfy(\.isFinite))
        XCTAssertEqual(t.indices.max(), UInt32(200 * 120 - 1))
        func mean(_ stage: SleepStage) -> Float {
            let tops = (0..<200).filter { s[$0 * s.count / 200] == stage }.map { i in
                (0..<120).map { t.vertices[($0 * 200 + i) * Terrain.stride + 1] }.max()!
            }
            return tops.reduce(0, +) / Float(tops.count)
        }
        XCTAssertGreaterThan(mean(.deep), mean(.light) * 1.2)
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
