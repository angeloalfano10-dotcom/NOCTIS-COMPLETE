import Foundation
import XCTest
@testable import NoctisCore

final class SkyTests: XCTestCase {
    private let limassol = (lat: 34.68, lon: 33.04)

    private func utc(_ s: String) -> Date {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        return f.date(from: s)!
    }

    // MARK: The sun

    func testSunriseAndSunsetInLimassolInDecember() throws {
        // Published times for mid December: sunrise about 06:48, sunset about 16:39 (UTC+2).
        let t = try XCTUnwrap(SunClock.riseAndSet(on: utc("2026-12-17T10:00:00Z"), lat: limassol.lat, lon: limassol.lon))
        XCTAssertEqual(t.rise.timeIntervalSince(utc("2026-12-17T04:48:00Z")), 0, accuracy: 6 * 60)
        XCTAssertEqual(t.set.timeIntervalSince(utc("2026-12-17T14:39:00Z")), 0, accuracy: 6 * 60)
    }

    func testTheSunStandsAboutThirtyTwoDegreesAtNoonInWinter() {
        // Solar noon in Limassol is about 11:40 local time, 09:40 UTC.
        let e = SunClock.elevation(at: utc("2026-12-21T09:40:00Z"), lat: limassol.lat, lon: limassol.lon)
        XCTAssertEqual(e, 90 - 34.68 - 23.44, accuracy: 1)
        XCTAssertLessThan(SunClock.elevation(at: utc("2026-12-21T22:00:00Z"), lat: limassol.lat, lon: limassol.lon), -40)
    }

    func testNoSunsetInThePolarSummer() {
        XCTAssertNil(SunClock.riseAndSet(on: utc("2026-06-21T12:00:00Z"), lat: 78.2, lon: 15.6))
    }

    // MARK: Weather

    func testWMOCodesBecomeWhatPeopleSee() {
        XCTAssertEqual(SkyCondition(wmo: 0), .clear)
        XCTAssertEqual(SkyCondition(wmo: 2), .partlyCloudy)
        XCTAssertEqual(SkyCondition(wmo: 3), .cloudy)
        XCTAssertEqual(SkyCondition(wmo: 45), .fog)
        XCTAssertEqual(SkyCondition(wmo: 53), .rain)
        XCTAssertEqual(SkyCondition(wmo: 81), .rain)
        XCTAssertEqual(SkyCondition(wmo: 73), .snow)
        XCTAssertEqual(SkyCondition(wmo: 96), .storm)
        XCTAssertEqual(CurrentWeather(place: "Limassol", condition: .rain, temperature: 14).pill, "Limassol · Rain 14°")
    }

    // MARK: The arc

    func testTheArcRunsFromFootToFootOverTheTop() {
        let a = SkyArc.point(0), top = SkyArc.point(0.5), b = SkyArc.point(1)
        XCTAssertEqual(a.y, SkyArc.footY, accuracy: 1e-9)
        XCTAssertEqual(b.y, SkyArc.footY, accuracy: 1e-9)
        XCTAssertEqual(top.x, 0.5, accuracy: 1e-9)
        XCTAssertEqual(top.y, SkyArc.topY, accuracy: 1e-9)
        XCTAssertLessThan(a.x, 0)
        XCTAssertGreaterThan(b.x, 1)
    }

    // MARK: The light comes from where the sun is

    func testTheShadowFallsAwayFromTheSun() {
        let morning = Sky.look(elevation: 6, isDay: true, arcProgress: 0.12, evening: 0, condition: .clear)
        let evening = Sky.look(elevation: 6, isDay: true, arcProgress: 0.88, evening: 1, condition: .clear)
        XCTAssertLessThan(morning.lightDirection.x, -0.5, "the morning sun is on the left, so the light comes from the left")
        XCTAssertGreaterThan(evening.lightDirection.x, 0.5)
        let noon = Sky.look(elevation: 32, isDay: true, arcProgress: 0.5, evening: 0.5, condition: .clear)
        XCTAssertGreaterThan(noon.lightDirection.y, morning.lightDirection.y, "the sun is higher at noon: a shorter shadow")
    }

    func testOvercastLightIsSoftAndClearLightIsSharp() {
        let clear = Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .clear)
        let grey = Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .cloudy)
        XCTAssertLessThan(clear.shadowSoftness, grey.shadowSoftness)
        XCTAssertGreaterThan(clear.shadowStrength, grey.shadowStrength)
    }

    func testYesterdaysForecastStillMakesThisMorningDay() {
        let yesterday = CurrentWeather(place: "Limassol", condition: .clear, temperature: 15, sunrise: utc("2026-12-16T04:47:00Z"),
                                       sunset: utc("2026-12-16T14:37:00Z"), nextSunrise: utc("2026-12-17T04:48:00Z"))
        func day(_ at: String) -> Bool { Sky.look(at: utc(at), weather: yesterday, lat: limassol.lat, lon: limassol.lon).isDay }
        XCTAssertTrue(day("2026-12-16T10:00:00Z"))
        XCTAssertFalse(day("2026-12-17T02:00:00Z"))
        XCTAssertTrue(day("2026-12-17T06:00:00Z"), "the morning after")
        XCTAssertTrue(day("2026-12-17T12:00:00Z"))
        XCTAssertFalse(day("2026-12-17T20:00:00Z"))
        XCTAssertTrue(day("2026-12-19T10:00:00Z"))
    }

    // MARK: Day turns into night slowly

    /// Steps through a whole day a minute at a time: nothing the page draws may jump from one minute to the next.
    func testADayChangesGraduallyEveryMinute() {
        for condition in SkyCondition.allCases {
            let weather = CurrentWeather(place: "Limassol", condition: condition, temperature: 15)
            var previous: SkyLook?
            var t = utc("2026-12-17T00:00:00Z")
            while t < utc("2026-12-18T00:00:00Z") {
                let look = Sky.look(at: t, weather: weather, lat: limassol.lat, lon: limassol.lon)
                if let p = previous {
                    let colorStep = zip(p.gradient, look.gradient).map { max(abs($0.r - $1.r), abs($0.g - $1.g), abs($0.b - $1.b)) }.max()!
                    XCTAssertLessThan(colorStep, 0.02, "\(condition) sky jumps at \(t)")
                    // The light as a whole (direction times strength) moves smoothly, also across sunrise and sunset.
                    let a = p.lightDirection, b = look.lightDirection
                    let ka = p.lightIntensity * p.shadowStrength, kb = look.lightIntensity * look.shadowStrength
                    let jump = sqrt(pow(a.x * ka - b.x * kb, 2) + pow(a.y * ka - b.y * kb, 2) + pow(a.z * ka - b.z * kb, 2))
                    XCTAssertLessThan(jump, 0.08, "\(condition) shadow jumps at \(t)")
                    XCTAssertLessThan(abs(p.lightIntensity - look.lightIntensity), 0.08, "\(condition) light jumps at \(t)")
                    XCTAssertLessThan(abs(p.stars - look.stars), 0.05)
                    XCTAssertLessThan(abs(p.glassTint - look.glassTint), 0.03)
                }
                previous = look
                t.addTimeInterval(60)
            }
        }
    }

    func testNightIsDarkAndMiddayIsBright() {
        let night = Sky.look(at: utc("2026-12-17T22:00:00Z"), weather: nil, lat: limassol.lat, lon: limassol.lon)
        let noon = Sky.look(at: utc("2026-12-17T09:40:00Z"), weather: nil, lat: limassol.lat, lon: limassol.lon)
        XCTAssertFalse(night.isDay)
        XCTAssertTrue(noon.isDay)
        XCTAssertLessThan(night.gradient[0].luminance, 0.01)
        XCTAssertGreaterThan(noon.gradient[2].luminance, 0.3)
        XCTAssertGreaterThan(night.stars, 0.9)
        XCTAssertEqual(noon.stars, 0)
        XCTAssertGreaterThan(noon.glassTint, night.glassTint, "white text needs more tint on a bright sky")
    }

    func testAWeatherChangeBlendsFromOneSkyToTheOther() {
        let a = Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .clear)
        let b = Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .rain)
        XCTAssertEqual(a.blended(to: b, 0).gradient, a.gradient)
        XCTAssertEqual(a.blended(to: b, 1).gradient, b.gradient)
        XCTAssertEqual(a.blended(to: b, 0.5).rain, 0.5, accuracy: 1e-9)
        XCTAssertEqual(a.blended(to: b, 1).condition, .rain)
    }

    func testRainMakesTheSillWet() {
        let rain = Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .rain)
        XCTAssertEqual(rain.sillWetness, 1)
        XCTAssertLessThan(rain.sillTop.luminance, Sky.look(elevation: 20, isDay: true, arcProgress: 0.3, evening: 0, condition: .clear).sillTop.luminance)
    }
}

final class CurrentWeatherTests: XCTestCase {
    func testTheWeatherNowWithTheSunsTimesInThePlacesOwnZone() throws {
        let body = """
        {"utc_offset_seconds":7200,
         "current":{"time":"2026-12-17T14:45","temperature_2m":14.4,"weather_code":61,"is_day":1},
         "daily":{"time":["2026-12-17","2026-12-18"],"sunrise":["2026-12-17T06:48","2026-12-18T06:49"],
                  "sunset":["2026-12-17T16:39","2026-12-18T16:40"]}}
        """
        let json = try XCTUnwrap(JSON.parse(Data(body.utf8)))
        let now = try OpenMeteo.current(from: json, place: Place(name: "Limassol", detail: "Cyprus", lat: 34.68, lon: 33.04))
        XCTAssertEqual(now.condition, .rain)
        XCTAssertEqual(now.temperature, 14)
        XCTAssertEqual(now.pill, "Limassol · Rain 14°")
        let f = ISO8601DateFormatter()
        XCTAssertEqual(now.sunrise, f.date(from: "2026-12-17T04:48:00Z"))
        XCTAssertEqual(now.sunset, f.date(from: "2026-12-17T14:39:00Z"))
        XCTAssertEqual(now.nextSunrise, f.date(from: "2026-12-18T04:49:00Z"))
    }

    func testNoCurrentBlockIsUnavailable() throws {
        let json = try XCTUnwrap(JSON.parse(Data("{\"daily\":{}}".utf8)))
        XCTAssertThrowsError(try OpenMeteo.current(from: json, place: Place(name: "X", detail: "", lat: 0, lon: 0)))
    }
}
