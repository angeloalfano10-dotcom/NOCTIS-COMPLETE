import Foundation
import XCTest
@testable import NoctisCore

final class SleepCoachTests: XCTestCase {
    private var utc: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        utc.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    override func setUp() {
        SleepCoach.timeText = { d in
            let c = Calendar(identifier: .gregorian)
            var u = c; u.timeZone = TimeZone(identifier: "UTC")!
            let x = u.dateComponents([.hour, .minute], from: d)
            return String(format: "%02d:%02d", x.hour!, x.minute!)
        }
    }

    /// A night of `quiet` hours that starts at `bed` on day `d - 1`, with `bursts` loud slices at the end.
    private func night(_ d: Int, bed hour: Int, _ minute: Int = 0, quiet: Double, bursts: Int = 0) -> SleepNight {
        SleepNightFixtures.quietNight(start: date(d - 1, hour, minute), quietHours: quiet, burstSlots: bursts)
    }

    func testAFirstNightHasNoComparison() {
        let n = night(17, bed: 23, quiet: 7.6)
        let v = SleepCoach.verdict(for: n, among: [n])
        XCTAssertEqual(v.title, "Now that’s a night.")
        XCTAssertEqual(v.line, "7 h 36 min in bed.")
        XCTAssertTrue(SleepCoach.figures(for: n, among: [n]).allSatisfy { $0.comparison == nil && $0.trend == .none })
        XCTAssertTrue(SleepCoach.patterns(nights: [n], calendar: utc).isEmpty)
    }

    func testLastNightAgainstTheUsual() {
        let week = (12...16).map { night($0, bed: 23, quiet: 7) }
        let last = night(17, bed: 23, quiet: 6)
        let all = week + [last]
        XCTAssertEqual(SleepCoach.verdict(for: last, among: all).line, "6 h in bed, 1 h less than your usual.")
        let quiet = SleepCoach.figures(for: last, among: all).first { $0.kind == .quiet }!
        XCTAssertEqual(quiet.comparison, "1 h less than usual")
        XCTAssertEqual(quiet.trend, .worse)
    }

    func testRestlessMomentsCountLouderPeriods() {
        var bytes = Data()
        for _ in 0..<6 { bytes.append(Data(repeating: 0, count: 120)); bytes.append(0x42) }
        let n = SleepNightFixtures.decode(bytes: bytes, start: date(16, 23))
        let f = SleepCoach.figures(for: n, among: [n]).first { $0.kind == .restless }!
        XCTAssertEqual(f.value, "6")
    }

    func testPatternsNeedThreeNightsAndTellTheAverage() {
        let nights = [night(15, bed: 23, quiet: 6), night(16, bed: 23, quiet: 7.5), night(17, bed: 23, quiet: 6.5)]
        let p = SleepCoach.patterns(nights: nights, calendar: utc)
        let avg = p.first { $0.id == "average" }!
        XCTAssertEqual(avg.title, "You average 6 h 40 min of calm a night")
        XCTAssertEqual(avg.detail, "2 of your last 3 nights came in under seven hours, the least most adults need.")
        let bed = p.first { $0.id == "bedtime" }!
        XCTAssertEqual(bed.title, "Your bedtime is steady")
    }

    func testAWanderingBedtimeBringsTheSteadyTip() {
        let nights = [night(14, bed: 22, quiet: 7.5), night(15, bed: 23, 30, quiet: 7.5),
                      night(16, bed: 21, 30, quiet: 7.5), night(17, bed: 23, 50, quiet: 7.5)]
        let tips = SleepCoach.tips(nights: nights, nextAlarm: nil, now: date(17, 8), calendar: utc)
        XCTAssertEqual(tips.first?.id, "steady")
        XCTAssertTrue(tips.first!.because.contains("swing by about"))
    }

    func testBedtimeLeavesSevenAndAHalfHoursPlusSettling() {
        // The fixtures settle in their first quiet run, so the usual settle is 0 and the bedtime is 7.5 h before.
        let nights = (14...17).map { night($0, bed: 23, quiet: 7.5) }
        let alarm = date(18, 6, 45)
        XCTAssertEqual(SleepCoach.bedtime(before: alarm, nights: nights), date(17, 23, 15))
        // No nights yet: a 15 minute settle is assumed.
        XCTAssertEqual(SleepCoach.bedtime(before: alarm, nights: []), date(17, 23, 0))
        let tips = SleepCoach.tips(nights: nights, nextAlarm: alarm, now: date(17, 20), calendar: utc)
        XCTAssertEqual(tips.first?.title, "In bed by 23:15")
    }

    func testShortNightsBringTheMoreTip() {
        let nights = (14...17).map { night($0, bed: 23, quiet: 5.5) }
        let tips = SleepCoach.tips(nights: nights, nextAlarm: nil, now: date(17, 8), calendar: utc)
        XCTAssertTrue(tips.contains { $0.id == "more" && $0.title == "Claw back 1 h 30 min" })
        XCTAssertLessThanOrEqual(tips.count, 3)
    }

    func testFeelingsLinkToQuietTime() {
        let nights = [night(13, bed: 23, quiet: 8), night(14, bed: 23, quiet: 5.5), night(15, bed: 23, quiet: 8),
                      night(16, bed: 23, quiet: 5.5)]
        var feelings: [UUID: MorningFeeling] = [:]
        feelings[nights[0].id] = .great; feelings[nights[1].id] = .meh
        feelings[nights[2].id] = .good; feelings[nights[3].id] = .awful
        let feel = SleepCoach.patterns(nights: nights, feelings: feelings, calendar: utc).first { $0.id == "feel" }
        XCTAssertEqual(feel?.title, "You feel best after 8 h")
    }

    func testEveryFeelingHasAReply() {
        XCTAssertEqual(MorningFeeling.allCases.count, 5)
        XCTAssertTrue(MorningFeeling.allCases.allSatisfy { !$0.reply.isEmpty && !$0.title.isEmpty })
    }
}
