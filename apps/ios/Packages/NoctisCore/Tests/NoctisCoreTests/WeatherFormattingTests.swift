import Foundation
import XCTest
@testable import NoctisCore

final class ScriptedHTTP: HTTPFetching, @unchecked Sendable {
    private let lock = NSLock()
    private(set) var urls: [URL] = []
    var answer: @Sendable (URL) throws -> Data = { _ in Data() }
    func data(from url: URL) async throws -> Data {
        lock.withLock { urls.append(url) }
        return try answer(url)
    }
}

final class WeatherTests: XCTestCase {
    /// A forecast shaped like Open-Meteo's: three days of hours from midnight today, in the place's time zone.
    func forecast(today: String = "2026-12-12", tomorrow: String = "2026-12-13", dayAfter: String = "2026-12-14",
                  temps: (Int) -> Double = { Double($0) / 4 }, codeAt7: Int = 2) -> JSON {
        var times: [JSON] = [], t: [JSON] = [], codes: [JSON] = [], rain: [JSON] = []
        for (d, day) in [today, tomorrow, dayAfter].enumerated() {
            for h in 0..<24 {
                let i = d * 24 + h
                times.append(.string(String(format: "%@T%02d:00", day, h)))
                t.append(.number(temps(i)))
                codes.append(.number(Double(h == 7 && d == 1 ? codeAt7 : 0)))
                rain.append(.number(5))
            }
        }
        return ["hourly": ["time": .array(times), "temperature_2m": .array(t), "weather_code": .array(codes), "precipitation_probability": .array(rain)],
                "daily": ["time": [.string(today), .string(tomorrow), .string(dayAfter)],
                          "temperature_2m_max": [20, 18.4, 19], "temperature_2m_min": [10, 11.5, 9],
                          "precipitation_probability_max": [0, 35, 10]]]
    }

    let place = Place(name: "Limassol", detail: "Cyprus", lat: 34.68, lon: 33.04)

    func testTomorrowAtSevenFromTheSecondDay() throws {
        let m = try OpenMeteo.morning(from: forecast(), place: place)
        XCTAssertEqual(m.place, "Limassol")
        XCTAssertEqual(m.tempAt7, 8, "hour 31 is 31 / 4 = 7.75 degrees, rounded")
        XCTAssertEqual(m.words, "Partly cloudy")
        XCTAssertEqual(m.high, 18)
        XCTAssertEqual(m.low, 12, "11.5 rounds up, like the Android app")
        XCTAssertEqual(m.rainChance, 35)
    }

    func testTheSlotIsFoundByTimeNotByPosition() throws {
        // a forecast that starts at 06:00 (not midnight): the 07:00 slot of tomorrow is still the one used
        var j = forecast()
        var times = j["hourly"]["time"].arrayValue
        times.removeFirst(6)
        var temps = j["hourly"]["temperature_2m"].arrayValue; temps.removeFirst(6)
        var codes = j["hourly"]["weather_code"].arrayValue; codes.removeFirst(6)
        j = ["hourly": ["time": .array(times), "temperature_2m": .array(temps), "weather_code": .array(codes)], "daily": j["daily"]]
        let m = try OpenMeteo.morning(from: j, place: place)
        XCTAssertEqual(m.tempAt7, 8)
        XCTAssertEqual(m.words, "Partly cloudy")
    }

    func testRoundingMatchesTheAndroidApp() {
        XCTAssertEqual(OpenMeteo.roundHalfUp(2.5), 3)
        XCTAssertEqual(OpenMeteo.roundHalfUp(-2.5), -2)
        XCTAssertEqual(OpenMeteo.roundHalfUp(-2.6), -3)
        XCTAssertEqual(OpenMeteo.roundHalfUp(0.49), 0)
        XCTAssertEqual(OpenMeteo.roundHalfUp(-0.4), 0)
    }

    func testBrokenForecastsAreUnavailableNotCrashes() {
        for j: JSON in [[:], ["daily": ["time": ["2026-12-12"]]], ["daily": ["time": ["a", "b"]], "hourly": ["time": []]],
                        ["daily": ["time": ["a", "b"]], "hourly": ["time": ["bT07:00"], "temperature_2m": [.null]]]] {
            XCTAssertThrowsError(try OpenMeteo.morning(from: j, place: place))
        }
    }

    func testMissingRainChanceIsZero() throws {
        var j = forecast()
        j = ["hourly": j["hourly"], "daily": ["time": j["daily"]["time"], "temperature_2m_max": j["daily"]["temperature_2m_max"],
                                              "temperature_2m_min": j["daily"]["temperature_2m_min"]]]
        XCTAssertEqual(try OpenMeteo.morning(from: j, place: place).rainChance, 0)
    }

    func testWeatherWords() {
        let table: [(Int, String)] = [(0, "Clear"), (1, "Mostly clear"), (2, "Partly cloudy"), (3, "Cloudy"), (45, "Fog"), (48, "Fog"),
                                      (51, "Drizzle"), (57, "Drizzle"), (61, "Rain"), (67, "Rain"), (71, "Snow"), (77, "Snow"),
                                      (80, "Showers"), (82, "Showers"), (85, "Snow showers"), (86, "Snow showers"),
                                      (95, "Thunderstorms"), (99, "Thunderstorms"), (4, "Mixed"), (58, "Mixed"), (-1, "Mixed")]
        for (code, words) in table { XCTAssertEqual(OpenMeteo.words(forCode: code), words, "code \(code)") }
    }

    func testPlacesFromTheGeocoder() {
        let j = JSON.parse(#"""
        {"results":[
          {"id":1,"name":"Limassol","latitude":34.67,"longitude":33.04,"country":"Cyprus","admin1":"Limassol District"},
          {"id":2,"name":"Singapore","latitude":1.29,"longitude":103.85,"country":"Singapore","admin1":"Singapore"},
          {"id":6,"name":"Berlin","latitude":52.52,"longitude":13.4,"country":"Germany","admin1":"Berlin"},
          {"id":3,"name":"Nowhere","latitude":1,"longitude":2},
          {"id":4,"name":"","latitude":1,"longitude":2},
          {"id":5,"name":"No coordinates"}
        ]}
        """#)!
        let p = OpenMeteo.places(j)
        XCTAssertEqual(p.map(\.name), ["Limassol", "Singapore", "Berlin", "Nowhere"])
        XCTAssertEqual(p[0].detail, "Limassol District, Cyprus")
        XCTAssertEqual(p[1].detail, "")            // nothing to add to "Singapore"
        XCTAssertEqual(p[2].detail, "Germany")     // "Berlin, Berlin, Germany" says "Berlin" twice
        XCTAssertEqual(p[3].detail, "")
        XCTAssertEqual(OpenMeteo.places([:]), [])
    }

    func testTimeZoneCities() {
        XCTAssertEqual(OpenMeteo.city(fromTimeZone: "Europe/London"), "London")
        XCTAssertEqual(OpenMeteo.city(fromTimeZone: "Asia/Nicosia"), "Nicosia")
        XCTAssertEqual(OpenMeteo.city(fromTimeZone: "America/Argentina/Buenos_Aires"), "Buenos Aires")
        XCTAssertEqual(OpenMeteo.city(fromTimeZone: "Asia/Ho_Chi_Minh"), "Ho Chi Minh")
        XCTAssertNil(OpenMeteo.city(fromTimeZone: "UTC"))
        XCTAssertNil(OpenMeteo.city(fromTimeZone: "GMT"))
        XCTAssertNil(OpenMeteo.city(fromTimeZone: "Etc/GMT+2"))
        XCTAssertNil(OpenMeteo.city(fromTimeZone: ""))
        XCTAssertNil(OpenMeteo.city(fromTimeZone: "Europe/"))
    }

    func testTheRequestsCarryOnlyWhatTheyNeed() async throws {
        let http = ScriptedHTTP()
        let forecastText = forecast().text
        http.answer = { url in
            if url.host == "geocoding-api.open-meteo.com" {
                return Data(#"{"results":[{"name":"London","latitude":51.5,"longitude":-0.12,"country":"United Kingdom","admin1":"England"}]}"#.utf8)
            }
            return Data(forecastText.utf8)
        }
        let weather = OpenMeteo(http: http)
        let guessed = await weather.guess(timeZoneIdentifier: "Europe/London")
        XCTAssertEqual(guessed?.name, "London")
        let m = try await weather.tomorrow(at: guessed!)
        XCTAssertEqual(m.tempAt7, 8)
        let search = http.urls[0], forecast = http.urls[1]
        XCTAssertEqual(search.path, "/v1/search")
        XCTAssertEqual(URLComponents(url: search, resolvingAgainstBaseURL: false)?.queryItems?.first { $0.name == "name" }?.value, "London")
        XCTAssertEqual(forecast.host, "api.open-meteo.com")
        let q = Dictionary(uniqueKeysWithValues: (URLComponents(url: forecast, resolvingAgainstBaseURL: false)?.queryItems ?? []).map { ($0.name, $0.value ?? "") })
        XCTAssertEqual(q["latitude"], "51.5")
        XCTAssertEqual(q["longitude"], "-0.12")
        XCTAssertEqual(q["timezone"], "auto")
        XCTAssertEqual(q["forecast_days"], "3")
        XCTAssertEqual(Set(q.keys), ["latitude", "longitude", "hourly", "daily", "timezone", "forecast_days"], "nothing else is sent")
    }

    func testBlankSearchAndFailures() async throws {
        let http = ScriptedHTTP()
        http.answer = { _ in throw WeatherError.unavailable }
        let weather = OpenMeteo(http: http)
        let blank = try await weather.search("   ")
        XCTAssertEqual(blank, [])
        XCTAssertEqual(http.urls.count, 0)
        let none = await weather.guess(timeZoneIdentifier: "UTC")
        XCTAssertNil(none)
        let failed = await weather.guess(timeZoneIdentifier: "Europe/London")
        XCTAssertNil(failed, "a guess that can't be made is no guess")
        do { _ = try await weather.search("x"); XCTFail("should throw") } catch {}
    }
}

final class FormattingTests: XCTestCase {
    var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "Asia/Nicosia")!
        return c
    }

    func date(_ y: Int, _ mo: Int, _ d: Int, _ h: Int, _ mi: Int) -> Date {
        calendar.date(from: DateComponents(year: y, month: mo, day: d, hour: h, minute: mi))!
    }

    func testNowLineLikeTheSite() {
        XCTAssertEqual(Words.nowLine(at: date(2026, 12, 12, 21, 14), calendar: calendar), "It’s 21:14. Good evening.")
        XCTAssertEqual(Words.nowLine(at: date(2026, 12, 12, 7, 5), calendar: calendar), "It’s 07:05. Good morning.")
        XCTAssertEqual(Words.nowLine(at: date(2026, 12, 12, 12, 0), calendar: calendar), "It’s 12:00. Good afternoon.")
        XCTAssertEqual(Words.nowLine(at: date(2026, 12, 12, 23, 59), calendar: calendar), "It’s 23:59. Time to wind down.")
        XCTAssertEqual(Words.nowLine(at: date(2026, 12, 12, 4, 59), calendar: calendar), "It’s 04:59. Time to wind down.")
    }

    func testGreetingByHour() {
        let expect: [(Int, String)] = [(4, "Good night"), (5, "Good morning"), (11, "Good morning"), (12, "Good afternoon"),
                                       (17, "Good afternoon"), (18, "Good evening"), (21, "Good evening"), (22, "Good night"), (0, "Good night")]
        for (h, g) in expect { XCTAssertEqual(Words.greeting(at: date(2026, 12, 12, h, 30), calendar: calendar), g, "hour \(h)") }
    }

    func testTomorrowKeyAcrossMonthsAndYears() {
        XCTAssertEqual(Words.tomorrowKey(from: date(2026, 12, 12, 21, 0), calendar: calendar), "2026-12-13")
        XCTAssertEqual(Words.tomorrowKey(from: date(2026, 12, 31, 23, 59), calendar: calendar), "2027-01-01")
        XCTAssertEqual(Words.tomorrowKey(from: date(2028, 2, 28, 12, 0), calendar: calendar), "2028-02-29")
    }

    func testFirstEventPrefersATimedOne() {
        let events = [CalendarEvent(title: "Fair", start: "2026-12-13 00:00", allDay: true),
                      CalendarEvent(title: "Dentist", start: "2026-12-13 09:30", allDay: false),
                      CalendarEvent(title: "Other day", start: "2026-12-14 08:00", allDay: false)]
        XCTAssertEqual(Words.firstEvent(on: "2026-12-13", in: events)?.title, "Dentist")
        XCTAssertEqual(Words.firstEvent(on: "2026-12-14", in: events)?.title, "Other day")
        XCTAssertEqual(Words.firstEvent(on: "2026-12-13", in: [events[0]])?.title, "Fair")
        XCTAssertNil(Words.firstEvent(on: "2026-12-20", in: events))
    }

    func testDayLabels() {
        let now = date(2026, 12, 12, 21, 14)
        XCTAssertEqual(Words.dayLabel("2026-12-12", now: now, calendar: calendar), "Today")
        XCTAssertEqual(Words.dayLabel("2026-12-13", now: now, calendar: calendar), "Tomorrow")
        XCTAssertEqual(Words.dayLabel("2026-12-15", now: now, calendar: calendar), "Tue 15 Dec")
        XCTAssertEqual(Words.dayLabel("garbage", now: now, calendar: calendar), "garbage")
    }

    func testWeatherLines() {
        let m = Morning(place: "Limassol", tempAt7: 14, words: "Clear", high: 19, low: 11, rainChance: 10)
        XCTAssertEqual(Words.weatherDetail(m), "High 19°, low 11°")
        var wet = m; wet.rainChance = 40
        XCTAssertEqual(Words.weatherDetail(wet), "High 19°, low 11°, 40% chance of rain")
    }

    func testEventTimes() {
        XCTAssertEqual(CalendarEvent(title: "a", start: "2026-12-13 09:30", allDay: false).time, "09:30")
        XCTAssertEqual(CalendarEvent(title: "a", start: "2026-12-13 00:00", allDay: true).time, "All day")
        XCTAssertEqual(CalendarEvent(title: "a", start: "2026-12-13", allDay: true).date, "2026-12-13")
    }
}

final class ModelCodingTests: XCTestCase {
    func testLocalDataSurvivesAFileRoundTripAndMissingKeys() throws {
        var d = LocalData()
        d.guest = true
        d.ai = AiSettings(nickname: "Gelo", personality: .calm, voice: .sarah, length: .detail, about: "x")
        d.aiRevision = 3; d.aiSentRevision = 2
        d.contacts = [Contact(name: "Mum", email: "mum@example.com")]
        d.place = Place(name: "Limassol", detail: "Cyprus", lat: 34.68, lon: 33.04)
        let back = try JSONDecoder().decode(LocalData.self, from: try JSONEncoder().encode(d))
        XCTAssertEqual(back, d)
        XCTAssertTrue(back.aiPending)
        XCTAssertFalse(back.contactsPending)
        // a file from an older version with fewer keys still loads
        let old = try JSONDecoder().decode(LocalData.self, from: Data(#"{"guest":true}"#.utf8))
        XCTAssertTrue(old.guest)
        XCTAssertEqual(old.ai, AiSettings())
        let empty = try JSONDecoder().decode(LocalData.self, from: Data("{}".utf8))
        XCTAssertEqual(empty, LocalData())
    }

    func testTheLinkAndItsKeyAreNotPartOfTheFile() throws {
        let text = String(decoding: try JSONEncoder().encode(LocalData()), as: UTF8.self)
        XCTAssertFalse(text.contains("key"))
        XCTAssertFalse(text.contains("channel"))
    }

    func testLinkRoundTripsForTheKeychain() throws {
        let link = Link(channel: "0123456789abcdef0123456789abcdef", key: Data(repeating: 7, count: 32), board: "NOCTIS",
                        linkedAt: Date(timeIntervalSince1970: 1_800_000_000))
        let back = try JSONDecoder().decode(Link.self, from: try JSONEncoder().encode(link))
        XCTAssertEqual(back, link)
    }

    func testSettingsFromTheBridgeUseDefaultsForWhatItDoesNotKnow() {
        // the bridge's own defaults are empty strings
        let s = AiSettings(json: ["nickname": "", "personality": "", "voice": "", "length": "brief", "about": ""])
        XCTAssertEqual(s, AiSettings())
        let odd = AiSettings(json: ["personality": "Sassy", "voice": "Zed", "length": "epic", "nickname": 5])
        XCTAssertEqual(odd, AiSettings())
        XCTAssertEqual(AiSettings(json: ["personality": "Calm", "voice": "Skye", "length": "detail", "nickname": "Gelo", "about": "Hi"]),
                       AiSettings(nickname: "Gelo", personality: .calm, voice: .skye, length: .detail, about: "Hi"))
    }

    func testStateFromTheRealBridgesShape() {
        // taken from app_state() in server/noctis_bridge.py
        let j = JSON.parse(#"""
        {"board":"NOCTIS","assistant":false,"calendar":{"available":true,"linked":true,"account":"a@b.co"},
         "gmail":{"available":true,"linked":true,"account":""},
         "settings":{"nickname":"Angelo","personality":"Calm","voice":"Skye","length":"short","about":"Hi"},
         "contacts":[{"name":"Mum","email":"mum@example.com"},{"name":"","email":"x@y.zz"}],
         "notes":[{"to":"Mum","subject":"Dinner","at":"2026-12-11 18:02"}],
         "now":"Saturday 12 December 2026, 21:14","voice_console":true}
        """#)!
        let s = RemoteState(json: j)
        XCTAssertFalse(s.assistant)
        XCTAssertTrue(s.gmail.linked)
        XCTAssertEqual(s.gmail.account, "", "Gmail is send-only, so there may be no account name")
        XCTAssertEqual(s.contacts.count, 1)
        XCTAssertEqual(s.notes.first?.to, "Mum")
        XCTAssertEqual(s.settings?.voice, .skye)
        XCTAssertTrue(s.voiceConsole)
        XCTAssertEqual(s.conn(.calendar).account, "a@b.co")
        // nothing there at all is an empty state, not a crash
        XCTAssertEqual(RemoteState(json: [:]).contacts, [])
        XCTAssertNil(RemoteState(json: [:]).settings)
    }

    func testEmailRule() {
        for ok in ["a@b.co", "mum@example.com", "first.last+tag@sub.example.org"] { XCTAssertTrue(Contact.isValidEmail(ok), ok) }
        for bad in ["", "a", "a@b", "a@@b.co", "a b@c.co", "@b.co", "a@.co", "a@b.", String(repeating: "x", count: 130) + "@b.co"] {
            XCTAssertFalse(Contact.isValidEmail(bad), bad)
        }
    }

    func testPersonNames() {
        XCTAssertEqual(Person(uid: "1", name: "Angelo Alfano", email: "a@b.co", verified: true, provider: .google).firstName, "Angelo")
        XCTAssertEqual(Person(uid: "1", name: "", email: "angelo.alfano@b.co", verified: true, provider: .password).firstName, "Angelo.alfano")
        XCTAssertEqual(Person(uid: "1", name: "  ", email: "", verified: false, provider: .apple).firstName, "")
        let who = Person(uid: "1", name: String(repeating: "n", count: 100), email: "a@b.co", verified: true, provider: .google).who
        XCTAssertEqual(who["name"].stringValue.count, 60)
    }

    func testErrorsHaveCalmWordsAndNoShouting() {
        let all: [String] = [BridgeError.invalidCode, .notLinked, .offline, .rateLimited, .noAnswer, .noAnswerToCode, .refused("x"), .forgotten,
                             .unreadable, .linkNotChecked, .tooLarge].map(\.message)
            + [AccountError.notConfigured, .emailInUse, .weakPassword, .noSuchAccount, .wrongCredentials, .invalidEmail, .needsRecentSignIn,
               .offline, .tooManyAttempts, .disabled, .notAvailableHere, .failed("")].map(\.message)
            + [Say.settingsSaved, Say.savedOnPhone, Say.savedForLater, Say.peopleUpdated, Say.unlinked, Say.unlinkedHere, Say.linked, Say.forgotten]
            + TrySaying.all
        for text in all {
            XCTAssertFalse(text.contains("!"), text)
            XCTAssertFalse(text.range(of: #"\bAI\b"#, options: .regularExpression) != nil, text)
            XCTAssertTrue(text.unicodeScalars.allSatisfy { $0.value < 0x2600 || $0.value == 0x2019 || $0.value == 0x201C || $0.value == 0x201D }, "no emoji: \(text)")
        }
    }

    func testRecentTimesReadAsMinutesAgo() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(Words.ago(now.addingTimeInterval(-20), now: now), "just now")
        XCTAssertEqual(Words.ago(now.addingTimeInterval(-125), now: now), "2 min ago")
        XCTAssertEqual(Words.ago(now.addingTimeInterval(-59 * 60), now: now), "59 min ago")
        XCTAssertFalse(Words.ago(now.addingTimeInterval(-2 * 3600), now: now).contains("ago"), "an hour or more shows the time")
    }
}
