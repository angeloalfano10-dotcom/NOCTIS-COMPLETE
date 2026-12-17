import XCTest
@testable import NoctisCore

final class SkyFadeTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_797_500_000) // 17 Dec 2026, mid-morning in Limassol
    private func weather(_ c: SkyCondition) -> CurrentWeather { CurrentWeather(place: "Limassol", condition: c, temperature: 14) }

    func testAChangeFadesOverSixSecondsAndNeverJumps() {
        var fade = SkyFade(weather(.clear), at: t0)
        fade.change(to: weather(.rain), at: t0.addingTimeInterval(10))
        XCTAssertTrue(fade.isFading(at: t0.addingTimeInterval(12)))
        XCTAssertFalse(fade.isFading(at: t0.addingTimeInterval(16.01)))
        var previous = fade.look(at: t0.addingTimeInterval(9), lat: nil, lon: nil)
        XCTAssertEqual(previous.rain, 0, accuracy: 1e-9)
        for i in 1...120 {
            let look = fade.look(at: t0.addingTimeInterval(9 + Double(i) * 0.1), lat: nil, lon: nil)
            XCTAssertLessThan(abs(look.rain - previous.rain), 0.06, "rain jumped at step \(i)")
            for (a, b) in zip(look.gradient, previous.gradient) {
                XCTAssertLessThan(abs(a.r - b.r) + abs(a.g - b.g) + abs(a.b - b.b), 0.06, "the sky jumped at step \(i)")
            }
            previous = look
        }
        XCTAssertEqual(previous.rain, Sky.look(at: t0.addingTimeInterval(21), weather: weather(.rain), lat: nil, lon: nil).rain, accuracy: 1e-9)
    }

    func testAChangeDuringAFadeWaitsItsTurn() {
        var fade = SkyFade(weather(.clear), at: t0)
        fade.change(to: weather(.rain), at: t0)
        fade.change(to: weather(.snow), at: t0.addingTimeInterval(2))
        XCTAssertEqual(fade.steps.count, 3)
        XCTAssertEqual(fade.steps[2].start, t0.addingTimeInterval(6))
        XCTAssertEqual(fade.weather?.condition, .snow)
        // Halfway through the second fade: rain going to snow, no clear left.
        let mid = fade.look(at: t0.addingTimeInterval(9), lat: nil, lon: nil)
        XCTAssertGreaterThan(mid.snow, 0)
        XCTAssertGreaterThan(mid.rain, 0)
        // Old steps are dropped once nothing needs them.
        fade.change(to: weather(.fog), at: t0.addingTimeInterval(60))
        XCTAssertEqual(fade.steps.map { $0.weather?.condition }, [.snow, .fog])
    }

    func testTheSameSkyWithANewTemperatureDoesNotFade() {
        var fade = SkyFade(weather(.clear), at: t0)
        fade.change(to: CurrentWeather(place: "Limassol", condition: .clear, temperature: 20), at: t0.addingTimeInterval(5))
        XCTAssertEqual(fade.steps.count, 1)
        XCTAssertEqual(fade.weather?.temperature, 20)
        XCTAssertFalse(fade.isFading(at: t0.addingTimeInterval(6)))
    }
}

final class MoonPhaseTests: XCTestCase {
    private func utc(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    func testKnownMoons() {
        // Full moon 24 Dec 2026 01:28 UTC, new moon 9 Dec 2026 00:52 UTC (published tables).
        XCTAssertEqual(MoonPhase.illumination(at: utc(2026, 12, 24, 1)), 1, accuracy: 0.02)
        XCTAssertEqual(MoonPhase.illumination(at: utc(2026, 12, 9, 1)), 0, accuracy: 0.02)
        XCTAssertEqual(MoonPhase.age(at: utc(2026, 12, 24, 1)), 0.5, accuracy: 0.03)
        let a = MoonPhase.age(at: utc(2026, 12, 17))
        XCTAssertGreaterThan(a, 0.2)
        XCTAssertLessThan(a, 0.35) // first quarter, waxing
    }
}

final class StageWordsTests: XCTestCase {
    func testUntil() {
        XCTAssertEqual(StageWords.until(20), "now")
        XCTAssertEqual(StageWords.until(15 * 60), "in 15 min")
        XCTAssertEqual(StageWords.until(2 * 3600), "in 2 h")
        XCTAssertEqual(StageWords.until(8 * 3600 + 15 * 60), "in 8 h 15 min")
        XCTAssertEqual(StageWords.until(18 * 3600 + 20 * 60), "in 18 h")
    }

    func testDay() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "UTC")!
        cal.locale = Locale(identifier: "en_US")
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 16, hour: 21))!
        XCTAssertEqual(StageWords.day(of: now.addingTimeInterval(3600), from: now, calendar: cal), "Today")
        XCTAssertEqual(StageWords.day(of: now.addingTimeInterval(10 * 3600), from: now, calendar: cal), "Tomorrow")
        XCTAssertEqual(StageWords.day(of: now.addingTimeInterval(58 * 3600), from: now, calendar: cal), "Saturday")
    }
}

final class TonightPanelTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_500_000)

    private func presentation(_ kind: TonightStateKind, _ action: TonightPrimaryAction) -> TonightPresentation {
        TonightPresentation(kind: kind, statusSummary: "", nextWakeDateText: nil, nextWakeTimeText: nil, wakeWindowText: nil,
                            lastConfirmedText: nil, deviceStartGuide: nil, primaryAction: action, canEditAlarm: true,
                            eyeMood: .rest, accessibilityOverview: "")
    }

    private func time(_ d: Date) -> String { "T\(Int(d.timeIntervalSince(now) / 60))" }

    func testWindDownShowsBedtimeAndHowLongIsLeft() {
        let alarm = now.addingTimeInterval(8 * 3600 + 15 * 60)
        let panel = TonightPanel.build(presentation: presentation(.evening, .startSleep), now: now, alarmAt: alarm,
                                       firstEvent: "Lecture 8:30 AM", weather: nil, linked: true, time: time)
        XCTAssertEqual(panel.strong, "Time to wind down.")
        XCTAssertEqual(panel.rows, [.init(label: "Tomorrow", value: "Lecture 8:30 AM"), .init(label: "Bed by", value: "T15 · in 15 min")])
        XCTAssertEqual(panel.button, "Start sleep")
    }

    func testPastBedtime() {
        let alarm = now.addingTimeInterval(7 * 3600)
        let panel = TonightPanel.build(presentation: presentation(.evening, .startSleep), now: now, alarmAt: alarm,
                                       firstEvent: nil, weather: nil, linked: true, time: time)
        XCTAssertEqual(panel.strong, "Past bedtime.")
    }

    func testOfflineAndUnlinked() {
        let off = TonightPanel.build(presentation: presentation(.disconnected, .refreshDevice), now: now, alarmAt: nil,
                                     firstEvent: nil, weather: nil, linked: true, time: time)
        XCTAssertEqual(off.strong, "NOCTIS is offline.")
        XCTAssertEqual(off.button, "Refresh NOCTIS")
        let unlinked = TonightPanel.build(presentation: presentation(.disconnected, .linkDevice), now: now, alarmAt: nil,
                                          firstEvent: "x", weather: nil, linked: false, time: time)
        XCTAssertEqual(unlinked.strong, "NOCTIS isn’t linked.")
        XCTAssertTrue(unlinked.rows.isEmpty)
    }

    func testMorningFollowsTheWeather() {
        let fog = CurrentWeather(place: "Limassol", condition: .fog, temperature: 9)
        let panel = TonightPanel.build(presentation: presentation(.morning, .reviewLastNight), now: now, alarmAt: nil,
                                       firstEvent: nil, weather: fog, linked: true, time: time)
        XCTAssertEqual(panel.strong, "Good morning.")
        XCTAssertEqual(panel.soft, "Foggy, 9°. Leave a bit early.")
        XCTAssertEqual(panel.button, "See last night")
    }

    func testEveryKindHasWords() {
        for kind in TonightStateKind.allCases {
            let panel = TonightPanel.build(presentation: presentation(kind, .startSleep), now: now,
                                           alarmAt: now.addingTimeInterval(9 * 3600), firstEvent: nil, weather: nil,
                                           linked: true, time: time)
            XCTAssertFalse(panel.strong.isEmpty)
            XCTAssertTrue(panel.strong.hasSuffix("."), panel.strong)
            XCTAssertFalse(panel.button.isEmpty)
        }
    }
}
