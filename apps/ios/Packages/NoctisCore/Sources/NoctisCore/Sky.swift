import Foundation

// The sky behind every page: what the weather is doing where the owner lives, where the sun or the moon stands, and the
// colours and light that follow from both. Everything here is plain numbers, so the screens only draw it and the tests can
// check it without a phone.

// MARK: - Colour

/// A colour as three channels from 0 to 1, in sRGB. Mixes in straight sRGB, which is what a designer's gradient does.
public struct SkyColor: Equatable, Sendable {
    public var r: Double
    public var g: Double
    public var b: Double

    public init(r: Double, g: Double, b: Double) {
        self.r = r
        self.g = g
        self.b = b
    }

    /// 0xRRGGBB.
    public init(_ hex: UInt32) {
        r = Double((hex >> 16) & 0xFF) / 255
        g = Double((hex >> 8) & 0xFF) / 255
        b = Double(hex & 0xFF) / 255
    }

    public func mixed(with other: SkyColor, _ t: Double) -> SkyColor {
        let t = min(max(t, 0), 1)
        return SkyColor(r: r + (other.r - r) * t, g: g + (other.g - g) * t, b: b + (other.b - b) * t)
    }

    public func scaled(_ k: Double) -> SkyColor {
        SkyColor(r: min(max(r * k, 0), 1), g: min(max(g * k, 0), 1), b: min(max(b * k, 0), 1))
    }

    /// Relative luminance, as WCAG measures it.
    public var luminance: Double {
        func ch(_ v: Double) -> Double { v <= 0.03928 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
        return 0.2126 * ch(r) + 0.7152 * ch(g) + 0.0722 * ch(b)
    }

    public var hex: UInt32 {
        func c(_ v: Double) -> UInt32 { UInt32((min(max(v, 0), 1) * 255).rounded()) }
        return (c(r) << 16) | (c(g) << 8) | c(b)
    }
}

// MARK: - Weather

/// What the sky is doing, in the few kinds a person tells apart by looking up.
public enum SkyCondition: String, CaseIterable, Codable, Sendable {
    case clear, partlyCloudy, cloudy, fog, rain, storm, snow

    /// From the WMO code Open-Meteo gives.
    public init(wmo code: Int) {
        switch code {
        case 0, 1: self = .clear
        case 2: self = .partlyCloudy
        case 3: self = .cloudy
        case 45, 48: self = .fog
        case 51...67, 80...82: self = .rain
        case 71...77, 85, 86: self = .snow
        case 95...99: self = .storm
        default: self = .partlyCloudy
        }
    }

    /// How it reads in the weather pill: "Rain", "Fog".
    public var words: String {
        switch self {
        case .clear: return "Clear"
        case .partlyCloudy: return "Partly cloudy"
        case .cloudy: return "Overcast"
        case .fog: return "Fog"
        case .rain: return "Rain"
        case .storm: return "Storm"
        case .snow: return "Snow"
        }
    }

    /// Whether the sun or the moon can be seen, and so casts a hard shadow.
    public var bodyVisible: Bool { self == .clear || self == .partlyCloudy }
}

/// The weather right now, where the owner lives.
public struct CurrentWeather: Equatable, Sendable {
    public var place: String
    public var condition: SkyCondition
    public var temperature: Int
    /// Today's sunrise and sunset, and tomorrow's sunrise, when the forecast has them.
    public var sunrise: Date?
    public var sunset: Date?
    public var nextSunrise: Date?

    public init(place: String, condition: SkyCondition, temperature: Int, sunrise: Date? = nil, sunset: Date? = nil,
                nextSunrise: Date? = nil) {
        self.place = place
        self.condition = condition
        self.temperature = temperature
        self.sunrise = sunrise
        self.sunset = sunset
        self.nextSunrise = nextSunrise
    }

    /// "Limassol · Rain 14°".
    public var pill: String { "\(place) · \(condition.words) \(temperature)°" }
}

// MARK: - The sun

/// Where the sun is, worked out from the date and the place (NOAA's simple formulas, good to a minute or two). Used when
/// the forecast has no sunrise, and for how high the sun stands between sunrise and sunset.
public enum SunClock {
    /// The sun's height above the horizon in degrees, below zero at night.
    public static func elevation(at date: Date, lat: Double, lon: Double) -> Double {
        let p = position(at: date, lon: lon)
        let latR = lat * .pi / 180
        let ha = p.hourAngle * .pi / 180
        let cosZ = sin(latR) * sin(p.declination) + cos(latR) * cos(p.declination) * cos(ha)
        return 90 - acos(min(max(cosZ, -1), 1)) * 180 / .pi
    }

    /// Sunrise and sunset on the UTC day that holds `date` (sun's centre at -0.833°, which allows for the air bending the
    /// light). Nil where the sun doesn't rise or set that day.
    public static func riseAndSet(on date: Date, lat: Double, lon: Double) -> (rise: Date, set: Date)? {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let noon = utc.date(bySettingHour: 12, minute: 0, second: 0, of: date) ?? date
        let p = position(at: noon, lon: lon)
        let latR = lat * .pi / 180
        let cosH = (cos(90.833 * .pi / 180) - sin(latR) * sin(p.declination)) / (cos(latR) * cos(p.declination))
        guard cosH > -1, cosH < 1 else { return nil }
        let h = acos(cosH) * 180 / .pi                         // degrees either side of solar noon
        let solarNoonMinutes = 720 - 4 * lon - p.equationOfTime
        let midnight = utc.startOfDay(for: date)
        return (midnight.addingTimeInterval((solarNoonMinutes - 4 * h) * 60),
                midnight.addingTimeInterval((solarNoonMinutes + 4 * h) * 60))
    }

    private struct Position {
        let declination: Double                                // radians
        let equationOfTime: Double                             // minutes
        let hourAngle: Double                                  // degrees
    }

    private static func position(at date: Date, lon: Double) -> Position {
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = TimeZone(identifier: "UTC")!
        let c = utc.dateComponents([.year, .hour, .minute, .second], from: date)
        let dayOfYear = Double(utc.ordinality(of: .day, in: .year, for: date) ?? 1)
        let hours = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60 + Double(c.second ?? 0) / 3600
        let year = c.year ?? 2026
        let daysInYear: Double = (year % 4 == 0 && (year % 100 != 0 || year % 400 == 0)) ? 366 : 365
        let g = 2 * .pi / daysInYear * (dayOfYear - 1 + (hours - 12) / 24)
        let eot = 229.18 * (0.000075 + 0.001868 * cos(g) - 0.032077 * sin(g) - 0.014615 * cos(2 * g) - 0.040849 * sin(2 * g))
        let decl = 0.006918 - 0.399912 * cos(g) + 0.070257 * sin(g) - 0.006758 * cos(2 * g) + 0.000907 * sin(2 * g)
            - 0.002697 * cos(3 * g) + 0.00148 * sin(3 * g)
        let trueSolarMinutes = hours * 60 + eot + 4 * lon
        return Position(declination: decl, equationOfTime: eot, hourAngle: trueSolarMinutes / 4 - 180)
    }
}

// MARK: - The arc the sun and the moon travel

/// The dotted arc across the top of every page. The sun walks it from sunrise (bottom left) to sunset (bottom right); the
/// moon walks the same arc through the night. Points are fractions of the page: x of its width, y of its height.
public enum SkyArc {
    // Two cubic curves, drawn on a 402 x 874 page and kept as fractions so the arc fits any iPhone.
    static let left: [(Double, Double)] = [(-30, 456), (6, 190), (112, 40), (201, 40)]
    static let right: [(Double, Double)] = [(201, 40), (290, 40), (396, 190), (432, 456)]

    /// The point at `progress` (0 at the left foot, 1 at the right foot).
    public static func point(_ progress: Double) -> (x: Double, y: Double) {
        let u = min(max(progress, 0), 1) * 2
        let (pts, t) = u <= 1 ? (left, u) : (right, u - 1)
        let s = 1 - t
        let x = s * s * s * pts[0].0 + 3 * s * s * t * pts[1].0 + 3 * s * t * t * pts[2].0 + t * t * t * pts[3].0
        let y = s * s * s * pts[0].1 + 3 * s * s * t * pts[1].1 + 3 * s * t * t * pts[2].1 + t * t * t * pts[3].1
        return (x / 402, y / 874)
    }

    /// The arc's two feet sit this low on the page; its top this high.
    public static let footY = 456.0 / 874
    public static let topY = 40.0 / 874
}

// MARK: - The moment

/// Which light the sky is in. The palette follows the sun's height, and leans warmer in the evening than in the morning.
public enum SkyPhase: String, CaseIterable, Sendable {
    case night, dawn, sunrise, morning, midday, afternoon, golden, dusk, evening
}

/// Everything a page needs to draw its sky and to light NOCTIS.
public struct SkyLook: Equatable, Sendable {
    public var phase: SkyPhase
    public var condition: SkyCondition
    /// The sun's height in degrees.
    public var sunElevation: Double
    /// True when the sun is up: the body on the arc is the sun, otherwise the moon.
    public var isDay: Bool
    /// Where the body stands on the arc, 0 to 1.
    public var arcProgress: Double
    /// Top to bottom, five stops evenly spaced over the page.
    public var gradient: [SkyColor]
    /// How visible the sun or moon is, 0 (hidden by cloud or below the horizon) to 1.
    public var bodyClarity: Double
    /// Stars, 0 to 1.
    public var stars: Double
    /// Cloud cover drawn, 0 to 1, and how dark the clouds are, 0 (white) to 1 (storm).
    public var clouds: Double
    public var cloudDarkness: Double
    public var rain: Double
    public var snow: Double
    public var fog: Double
    public var lightning: Bool

    /// The stone sill NOCTIS stands on: its top and its front face.
    public var sillTop: SkyColor
    public var sillFront: SkyColor
    /// How wet the sill looks: shiny and dark in the rain.
    public var sillWetness: Double

    /// The light on NOCTIS. `lightDirection` points from NOCTIS towards the light: x right, y up, z towards the viewer.
    public var lightDirection: (x: Double, y: Double, z: Double)
    public var lightColor: SkyColor
    public var lightIntensity: Double
    /// How soft the shadow's edge is, 0 (a sharp sun) to 1 (no direct light at all).
    public var shadowSoftness: Double
    /// How dark the shadow is, 0 to 1.
    public var shadowStrength: Double
    public var ambientColor: SkyColor
    public var ambientIntensity: Double

    /// How much the cards over the sky are tinted so white text stays readable on it, 0 to 1.
    public var glassTint: Double

    /// NOCTIS's light and its sill, in the mockup's numbers.
    public var stage: StageLight
    /// The glass over the sky: light or dark, and the colour of the words on it.
    public var tone: StageTone

    /// Part of the way from this look to `other`: what the page draws while the weather changes, over several seconds.
    public func blended(to other: SkyLook, _ t: Double) -> SkyLook {
        let t = min(max(t, 0), 1)
        func m(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        var out = t < 0.5 ? self : other
        out.sunElevation = m(sunElevation, other.sunElevation)
        out.arcProgress = m(arcProgress, other.arcProgress)
        out.gradient = zip(gradient, other.gradient).map { $0.mixed(with: $1, t) }
        out.bodyClarity = m(bodyClarity, other.bodyClarity)
        out.stars = m(stars, other.stars)
        out.clouds = m(clouds, other.clouds)
        out.cloudDarkness = m(cloudDarkness, other.cloudDarkness)
        out.rain = m(rain, other.rain)
        out.snow = m(snow, other.snow)
        out.fog = m(fog, other.fog)
        out.lightning = other.lightning && t > 0.6
        out.sillTop = sillTop.mixed(with: other.sillTop, t)
        out.sillFront = sillFront.mixed(with: other.sillFront, t)
        out.sillWetness = m(sillWetness, other.sillWetness)
        out.lightDirection = (m(lightDirection.x, other.lightDirection.x), m(lightDirection.y, other.lightDirection.y),
                              m(lightDirection.z, other.lightDirection.z))
        out.lightColor = lightColor.mixed(with: other.lightColor, t)
        out.lightIntensity = m(lightIntensity, other.lightIntensity)
        out.shadowSoftness = m(shadowSoftness, other.shadowSoftness)
        out.shadowStrength = m(shadowStrength, other.shadowStrength)
        out.ambientColor = ambientColor.mixed(with: other.ambientColor, t)
        out.ambientIntensity = m(ambientIntensity, other.ambientIntensity)
        out.glassTint = m(glassTint, other.glassTint)
        out.stage = stage.mixed(with: other.stage, t)
        out.tone = tone.mixed(with: other.tone, t)
        return out
    }

    public static func == (a: SkyLook, b: SkyLook) -> Bool {
        a.phase == b.phase && a.condition == b.condition && a.sunElevation == b.sunElevation && a.isDay == b.isDay
            && a.arcProgress == b.arcProgress && a.gradient == b.gradient && a.lightDirection.x == b.lightDirection.x
            && a.lightDirection.y == b.lightDirection.y && a.lightDirection.z == b.lightDirection.z
            && a.stage == b.stage && a.tone == b.tone
    }
}

public enum Sky {
    /// The look of the sky at `date`, for weather that may not have loaded yet. With no weather the sky is clear; with no
    /// place, the sun is worked out for Limassol, where offhours is.
    public static func look(at date: Date, weather: CurrentWeather?, lat: Double?, lon: Double?, calendar: Calendar = .current) -> SkyLook {
        let lat = lat ?? 34.68, lon = lon ?? 33.04
        let elevation = SunClock.elevation(at: date, lat: lat, lon: lon)
        let (rise, set, nextRise, prevSet) = times(around: date, weather: weather, lat: lat, lon: lon)
        let isDay = date >= rise && date < set
        let progress: Double
        if isDay {
            progress = date.timeIntervalSince(rise) / max(set.timeIntervalSince(rise), 1)
        } else if date >= set {
            progress = date.timeIntervalSince(set) / max(nextRise.timeIntervalSince(set), 1)
        } else {
            progress = date.timeIntervalSince(prevSet) / max(rise.timeIntervalSince(prevSet), 1)
        }
        // Morning light turns into evening light slowly around noon, and back around midnight, so the palette never
        // switches at once.
        let p = min(max(progress, 0), 1)
        let evening = isDay ? smooth((p - 0.35) / 0.3) : 1 - smooth((p - 0.35) / 0.3)
        return look(elevation: elevation, isDay: isDay, arcProgress: p, evening: evening,
                    condition: weather?.condition ?? .clear)
    }

    private static func times(around date: Date, weather: CurrentWeather?, lat: Double, lon: Double)
        -> (rise: Date, set: Date, nextRise: Date, prevSet: Date) {
        let day: TimeInterval = 86_400
        // The forecast's own times when they are for today; the sun's own otherwise.
        let computed = SunClock.riseAndSet(on: date, lat: lat, lon: lon)
        var rise = weather?.sunrise ?? computed?.rise ?? date.addingTimeInterval(-6 * 3600)
        var set = weather?.sunset ?? computed?.set ?? date.addingTimeInterval(6 * 3600)
        // A stale forecast: move its times onto today. A day after a sunrise the next one is due, so yesterday's never last
        // into this morning.
        while rise.timeIntervalSince(date) > day / 2 + 6 * 3600 { rise -= day; set -= day }
        while date.timeIntervalSince(rise) >= day { rise += day; set += day }
        let nextRise = weather?.nextSunrise.flatMap { $0 > set ? $0 : nil } ?? rise.addingTimeInterval(day)
        let prevSet = set.addingTimeInterval(-day)
        return (rise, set, nextRise, prevSet)
    }

    /// The look for a sun at `elevation`, which is the part the tests drive directly.
    /// `evening` runs from 0 (morning light) to 1 (evening light).
    public static func look(elevation: Double, isDay: Bool, arcProgress: Double, evening: Double, condition: SkyCondition) -> SkyLook {
        let phase = phase(elevation: elevation, evening: evening > 0.5)
        let clearSky = zip(clearGradient(elevation: elevation, evening: false), clearGradient(elevation: elevation, evening: true))
            .map { $0.mixed(with: $1, evening) }
        // Day or night weather palette, faded across the horizon.
        let dayness = smooth((elevation + 6) / 12)
        let weather = weatherGradient(condition, dayness: dayness)
        let amount = weatherAmount(condition)
        let gradient = zip(clearSky, weather).map { $0.mixed(with: $1, amount) }

        let night = 1 - dayness
        let stars: Double = {
            let base = smooth((-elevation - 4) / 10)
            switch condition {
            case .clear: return base
            case .partlyCloudy: return base * 0.6
            default: return 0
            }
        }()
        let clouds: Double
        let darkness: Double
        switch condition {
        case .clear: clouds = 0.12; darkness = 0
        case .partlyCloudy: clouds = 0.5; darkness = 0.1
        case .cloudy: clouds = 1; darkness = 0.55
        case .fog: clouds = 0.25; darkness = 0.1
        case .rain: clouds = 1; darkness = 0.8
        case .storm: clouds = 1; darkness = 1
        case .snow: clouds = 0.8; darkness = 0.25
        }

        // The light: from the sun or moon's place on the arc.
        let arc = SkyArc.point(arcProgress)
        let side = min(max((arc.x - 0.5) / 0.575, -1.1), 1.1)
        let heightFraction = (SkyArc.footY - arc.y) / (SkyArc.footY - SkyArc.topY)
        var elevationDeg = 10 + heightFraction * (isDay ? 36 : 30)
        var lateral = min(max(side * 2.2, -1.2), 1.2)
        if condition == .storm { lateral = 0.65; elevationDeg = 32 }  // the flash is on the right of the sky
        let e = elevationDeg * .pi / 180
        // In front of NOCTIS in sun (so its face is lit, as in the mockup), behind it under cloud.
        let frontness = StageLight.at(elevation: elevation, evening: evening, condition: condition).frontness
        let h = (x: lateral, z: frontness * 1.2)
        let n = max(sqrt(h.x * h.x + h.z * h.z), 0.001)
        let direction = (x: h.x / n * cos(e), y: sin(e), z: h.z / n * cos(e))

        let clarity: Double
        switch condition {
        case .clear: clarity = 1
        case .partlyCloudy: clarity = 0.75
        case .snow, .fog, .cloudy: clarity = 0.18
        case .rain: clarity = 0.08
        case .storm: clarity = 0
        }
        let low = 1 - smooth((elevation - 2) / 14)             // warm light near the horizon
        let lightColor: SkyColor
        let intensity: Double
        if isDay {
            let warm = SkyColor(0xFFB98A).mixed(with: SkyColor(0xFFC070), evening)
            lightColor = SkyColor(0xFFF4E4).mixed(with: warm, low).mixed(with: SkyColor(0xE6EDF6), 1 - clarity)
            intensity = 0.9 + 0.5 * clarity
        } else {
            lightColor = condition == .storm ? SkyColor(0xDDE4FF) : SkyColor(0xCDD8FF)
            intensity = condition == .storm ? 0.9 : 0.55 * max(clarity, 0.35)
        }
        // Near the arc's feet the sun or moon is on the horizon: its light fades out there, so the light can hand over from
        // the moon to the sun (and back) with nothing to see jump.
        let foot = min(arcProgress, 1 - arcProgress)
        let fade = condition == .storm ? 1 : smooth(foot / 0.07)
        let intensityFaded = intensity * fade
        let softness = condition == .storm ? 0.3 : 1 - clarity * 0.85
        let shadow = (condition == .storm ? 0.7 : 0.25 + 0.5 * clarity) * fade
        let ambient = gradient[3].mixed(with: SkyColor(0xFFFFFF), 0.35)
        let ambientIntensity = isDay ? 0.35 + 0.35 * (1 - clarity) : 0.18 + 0.1 * (1 - clarity)

        // The sill: pale stone lit by the sky, darker and bluer at night, dark and shiny in the rain.
        let stoneDay = SkyColor(0xEFEAE1)
        let stoneNight = SkyColor(0x5A64A8)
        var top = stoneNight.mixed(with: stoneDay, dayness).mixed(with: gradient[4], 0.28)
        let wet: Double = condition == .rain ? 1 : (condition == .storm ? 0.8 : 0)
        if wet > 0 { top = top.mixed(with: gradient[2].scaled(0.85), 0.55 * wet) }
        if condition == .snow { top = top.mixed(with: SkyColor(0xF7FAFD), 0.7 * dayness + 0.2) }
        let front = top.scaled(0.72 - 0.12 * night)

        // White text needs more tint on a bright sky; on a dark one the glass stays almost clear, so it reads as glass and
        // not as a black slab.
        let brightest = gradient.prefix(4).map(\.luminance).max() ?? 0
        let tint = min(max((brightest - 0.08) / 0.7, 0), 1) * 0.26 + 0.08

        return SkyLook(
            phase: phase, condition: condition, sunElevation: elevation, isDay: isDay, arcProgress: arcProgress,
            gradient: gradient, bodyClarity: clarity * smooth(foot / 0.03), stars: stars, clouds: clouds, cloudDarkness: darkness,
            rain: condition == .rain ? 1 : (condition == .storm ? 0.8 : 0), snow: condition == .snow ? 1 : 0,
            fog: condition == .fog ? 1 : 0, lightning: condition == .storm, sillTop: top, sillFront: front,
            sillWetness: wet, lightDirection: direction, lightColor: lightColor, lightIntensity: intensityFaded,
            shadowSoftness: softness, shadowStrength: shadow, ambientColor: ambient, ambientIntensity: ambientIntensity,
            glassTint: tint,
            stage: StageLight.at(elevation: elevation, evening: evening, condition: condition),
            tone: StageTone.at(elevation: elevation, evening: evening, condition: condition))
    }

    static func phase(elevation e: Double, evening: Bool) -> SkyPhase {
        switch e {
        case ..<(-12): return .night
        case ..<(-4): return evening ? .evening : .dawn
        case ..<4: return evening ? .dusk : .sunrise
        case ..<14: return evening ? .golden : .morning
        case ..<32: return evening ? .afternoon : .morning
        default: return .midday
        }
    }

    // MARK: Palettes

    private struct Key {
        let elevation: Double
        let stops: [UInt32]
    }

    private static let morningKeys: [Key] = [
        Key(elevation: -18, stops: [0x02030A, 0x060A20, 0x0C1436, 0x141C48, 0x19204E]),
        Key(elevation: -9, stops: [0x080C2A, 0x1F2766, 0x68508F, 0xD6808E, 0xF8B79A]),
        Key(elevation: 0, stops: [0x46589E, 0x9876B2, 0xEE9C92, 0xFFC38E, 0xFFE4BC]),
        Key(elevation: 12, stops: [0x5A9AEA, 0x7AAEF0, 0xA6CBF5, 0xD2E4F6, 0xFFF0DA]),
        Key(elevation: 30, stops: [0x1C6BDD, 0x3A85EB, 0x6FA9F2, 0xA8CDF7, 0xCDE4FA]),
    ]
    private static let eveningKeys: [Key] = [
        Key(elevation: -18, stops: [0x03051A, 0x090E32, 0x141C56, 0x1E2566, 0x262D76]),
        Key(elevation: -8, stops: [0x0E0C34, 0x2A2266, 0x6A3A80, 0xC25E78, 0xF09080]),
        Key(elevation: -2, stops: [0x151040, 0x3F2470, 0xA64278, 0xF06C5E, 0xFFAC72]),
        Key(elevation: 8, stops: [0x4B6DB6, 0x9C9AC6, 0xF0B286, 0xFFC676, 0xFFE1A6]),
        Key(elevation: 30, stops: [0x1C6BDD, 0x3A85EB, 0x6FA9F2, 0xA8CDF7, 0xCDE4FA]),
    ]

    static func clearGradient(elevation: Double, evening: Bool) -> [SkyColor] {
        let keys = evening ? eveningKeys : morningKeys
        if elevation <= keys[0].elevation { return keys[0].stops.map(SkyColor.init) }
        for i in 1..<keys.count where elevation <= keys[i].elevation {
            let a = keys[i - 1], b = keys[i]
            // Straight between the keys: an even pace through dawn and dusk, with no fast middle.
            let t = (elevation - a.elevation) / (b.elevation - a.elevation)
            return zip(a.stops, b.stops).map { SkyColor($0).mixed(with: SkyColor($1), t) }
        }
        return keys[keys.count - 1].stops.map(SkyColor.init)
    }

    static func weatherAmount(_ c: SkyCondition) -> Double {
        switch c {
        case .clear: return 0
        case .partlyCloudy: return 0.18
        case .cloudy: return 0.85
        case .fog: return 0.9
        case .rain: return 0.92
        case .storm: return 0.95
        case .snow: return 0.85
        }
    }

    static func weatherGradient(_ c: SkyCondition, dayness: Double) -> [SkyColor] {
        let (day, night): ([UInt32], [UInt32])
        switch c {
        case .clear, .partlyCloudy, .cloudy:
            day = [0x363E4C, 0x4A5362, 0x7C8695, 0xA9B1BC, 0xC3C9D0]
            night = [0x0F1218, 0x1A1F2A, 0x272E3C, 0x353D4D, 0x424A5A]
        case .fog:
            day = [0xB9C0C6, 0xC5CACD, 0xCCCFD0, 0xE1DDD3, 0xEFE6D3]
            night = [0x1C1F26, 0x262A32, 0x30343C, 0x3A3D44, 0x44464C]
        case .rain:
            day = [0x1E2A40, 0x2E3F5C, 0x46597C, 0x61769A, 0x7A8DAD]
            night = [0x070B16, 0x0E1626, 0x17233A, 0x22304A, 0x2B3A56]
        case .storm:
            day = [0x1A1C30, 0x262A48, 0x3A3F66, 0x4F5580, 0x606690]
            night = [0x05060F, 0x0E1030, 0x1B1F4A, 0x2A2F66, 0x333A78]
        case .snow:
            day = [0xA9B9CD, 0xBAC7D6, 0xC4D0DE, 0xDCE4EE, 0xF0F4F9]
            night = [0x1E2636, 0x29334A, 0x34405A, 0x45526C, 0x56637E]
        }
        return zip(night, day).map { SkyColor($0).mixed(with: SkyColor($1), dayness) }
    }

    public static func smooth(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}
