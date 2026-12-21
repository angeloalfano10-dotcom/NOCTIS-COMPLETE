import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

public enum WeatherError: Error, Equatable, Sendable {
    case unavailable
}

/// Fetches a web address. Behind a protocol so the weather code runs on canned answers in the tests.
public protocol HTTPFetching: Sendable {
    func data(from url: URL) async throws -> Data
}

/// URLSession without cookies or a cache, and without a referrer. Throws on any answer that isn't a success.
public struct URLSessionFetcher: HTTPFetching {
    private let session: URLSession

    public init(configuration: URLSessionConfiguration = .ephemeral) {
        configuration.timeoutIntervalForRequest = 15
        session = URLSession(configuration: configuration)
    }

    public func data(from url: URL) async throws -> Data {
        let (data, response) = try await session.data(from: url)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { throw WeatherError.unavailable }
        return data
    }
}

/// Tomorrow morning's weather, and places to get it for.
public protocol WeatherServing: Sendable {
    func search(_ query: String) async throws -> [Place]
    /// A first guess with no location permission: the city in the phone's time zone.
    func guess(timeZoneIdentifier: String) async -> Place?
    func tomorrow(at place: Place) async throws -> Morning
    /// The weather right now, with today's sunrise and sunset: what the sky behind every page shows.
    func now(at place: Place) async throws -> CurrentWeather
}

extension WeatherServing {
    public func now(at place: Place) async throws -> CurrentWeather { throw WeatherError.unavailable }
}

/// Optional endpoint and API key overrides for weather requests.
/// Defaults to free Open-Meteo endpoints with no API key required.
public struct WeatherConfig: Equatable, Sendable {
    public var forecastURL: String
    public var geocodingURL: String
    public var apiKey: String?

    public static let standard = WeatherConfig.fromEnvironment()

    public init(forecastURL: String = "https://api.open-meteo.com/v1/forecast",
                geocodingURL: String = "https://geocoding-api.open-meteo.com/v1/search",
                apiKey: String? = nil) {
        self.forecastURL = forecastURL
        self.geocodingURL = geocodingURL
        let trimmed = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.apiKey = trimmed.isEmpty ? nil : trimmed
    }

    public static func fromEnvironment(_ env: [String: String] = ProcessInfo.processInfo.environment) -> WeatherConfig {
        let info = Bundle.main.infoDictionary ?? [:]
        func setting(_ envKey: String, _ plistKey: String) -> String? {
            if let v = env[envKey]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty { return v }
            if let v = (info[plistKey] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty, !v.hasPrefix("$(") { return v }
            return nil
        }
        return WeatherConfig(
            forecastURL: setting("NOCTIS_WEATHER_FORECAST_URL", "NoctisWeatherForecastURL") ?? "https://api.open-meteo.com/v1/forecast",
            geocodingURL: setting("NOCTIS_WEATHER_GEOCODING_URL", "NoctisWeatherGeocodingURL") ?? "https://geocoding-api.open-meteo.com/v1/search",
            apiKey: setting("NOCTIS_WEATHER_API_KEY", "NoctisWeatherAPIKey")
        )
    }
}

/// Configurable Open-Meteo client. Only the place's name or coordinates leave the phone.
public struct OpenMeteo: WeatherServing {
    private let http: any HTTPFetching
    private let config: WeatherConfig

    public init(http: any HTTPFetching = URLSessionFetcher(), config: WeatherConfig = .standard) {
        self.http = http
        self.config = config
    }

    private func get(_ base: String, _ items: [(String, String)]) async throws -> JSON {
        guard var parts = URLComponents(string: base) else { throw WeatherError.unavailable }
        var query = items.map { URLQueryItem(name: $0.0, value: $0.1) }
        if let apiKey = config.apiKey {
            query.append(URLQueryItem(name: "apikey", value: apiKey))
        }
        parts.queryItems = query
        guard let url = parts.url, let json = JSON.parse(try await http.data(from: url)) else { throw WeatherError.unavailable }
        return json
    }

    public func search(_ query: String) async throws -> [Place] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if q.isEmpty { return [] }
        let j = try await get(config.geocodingURL,
                              [("name", q), ("count", "6"), ("language", "en")])
        return Self.places(j)
    }

    static func places(_ j: JSON) -> [Place] {
        j["results"].arrayValue.compactMap { o in
            guard let lat = o["latitude"].double, let lon = o["longitude"].double, !o["name"].stringValue.isEmpty else { return nil }
            var detail: [String] = []
            let name = o["name"].stringValue
            // "Berlin, Berlin, Germany" reads as "Germany" under "Berlin": a part that repeats the name adds nothing.
            for part in [o["admin1"].stringValue, o["country"].stringValue] where !part.isEmpty && part != name && !detail.contains(part) { detail.append(part) }
            return Place(name: name, detail: detail.joined(separator: ", "), lat: lat, lon: lon)
        }
    }

    /// "Europe/London" is London, "America/Argentina/Buenos_Aires" is Buenos Aires. Nothing for UTC and the like.
    static func city(fromTimeZone id: String) -> String? {
        guard let last = id.split(separator: "/").last, id.contains("/"), !id.hasSuffix("/"), !id.hasPrefix("Etc/") else { return nil }
        let city = last.replacingOccurrences(of: "_", with: " ")
        guard city.count > 2, city.first?.isUppercase == true else { return nil }
        return city
    }

    public func guess(timeZoneIdentifier: String) async -> Place? {
        guard let city = Self.city(fromTimeZone: timeZoneIdentifier) else { return nil }
        return (try? await search(city))?.first
    }

    public func tomorrow(at place: Place) async throws -> Morning {
        let j = try await get(config.forecastURL, [
            ("latitude", String(place.lat)), ("longitude", String(place.lon)),
            ("hourly", "temperature_2m,weather_code,precipitation_probability"),
            ("daily", "temperature_2m_max,temperature_2m_min,precipitation_probability_max"),
            ("timezone", "auto"), ("forecast_days", "3"),
        ])
        return try Self.morning(from: j, place: place)
    }

    public func now(at place: Place) async throws -> CurrentWeather {
        let j = try await get(config.forecastURL, [
            ("latitude", String(place.lat)), ("longitude", String(place.lon)),
            ("current", "temperature_2m,weather_code,is_day"),
            ("daily", "sunrise,sunset"),
            ("timezone", "auto"), ("forecast_days", "2"),
        ])
        return try Self.current(from: j, place: place)
    }

    /// Open-Meteo gives local times without a zone ("2026-12-17T06:48") and the place's offset from UTC beside them.
    static func current(from j: JSON, place: Place) throws -> CurrentWeather {
        guard let temp = j["current"]["temperature_2m"].double, let code = j["current"]["weather_code"].int else {
            throw WeatherError.unavailable
        }
        let offset = j["utc_offset_seconds"].int ?? 0
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(secondsFromGMT: offset)
        f.dateFormat = "yyyy-MM-dd'T'HH:mm"
        func time(_ list: JSON, _ i: Int) -> Date? { list[i].string.flatMap { f.date(from: $0) } }
        return CurrentWeather(place: place.name, condition: SkyCondition(wmo: code), temperature: roundHalfUp(temp),
                              sunrise: time(j["daily"]["sunrise"], 0), sunset: time(j["daily"]["sunset"], 0),
                              nextSunrise: time(j["daily"]["sunrise"], 1))
    }

    /// Tomorrow is the second day the forecast lists, in the place's own time zone, so the 7:00 slot is the right one
    /// wherever the phone is.
    static func morning(from j: JSON, place: Place) throws -> Morning {
        let days = j["daily"]["time"].arrayValue.compactMap(\.string)
        guard days.count >= 2 else { throw WeatherError.unavailable }
        let day = days[1]
        let hours = j["hourly"]["time"].arrayValue.compactMap(\.string)
        guard !hours.isEmpty else { throw WeatherError.unavailable }
        let slot = min(hours.firstIndex(of: "\(day)T07:00") ?? 31, hours.count - 1)

        func number(_ list: JSON, _ i: Int) -> Double? { list[i].double }
        guard let temp = number(j["hourly"]["temperature_2m"], slot),
              let high = number(j["daily"]["temperature_2m_max"], 1),
              let low = number(j["daily"]["temperature_2m_min"], 1) else { throw WeatherError.unavailable }
        let code = j["hourly"]["weather_code"][slot].int ?? -1
        let rain = j["daily"]["precipitation_probability_max"][1].int ?? 0
        return Morning(place: place.name, tempAt7: roundHalfUp(temp), words: words(forCode: code),
                       high: roundHalfUp(high), low: roundHalfUp(low), rainChance: rain)
    }

    /// Like Kotlin's roundToInt, so the numbers match the Android app: -2.5 is -2.
    static func roundHalfUp(_ x: Double) -> Int { Int((x + 0.5).rounded(.down)) }

    static func words(forCode code: Int) -> String {
        switch code {
        case 0: return "Clear"
        case 1: return "Mostly clear"
        case 2: return "Partly cloudy"
        case 3: return "Cloudy"
        case 45, 48: return "Fog"
        case 51...57: return "Drizzle"
        case 61...67: return "Rain"
        case 71...77: return "Snow"
        case 80...82: return "Showers"
        case 85, 86: return "Snow showers"
        case 95...99: return "Thunderstorms"
        default: return "Mixed"
        }
    }
}
