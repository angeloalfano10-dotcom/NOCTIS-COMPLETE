import Foundation

// MARK: - Weather changes, faded

/// The weather a page's sky shows, and how it changes. The time of day already moves the sky continuously (the look is worked
/// out from the sun's height at every frame); a change of weather fades from the old sky to the new one over several seconds.
/// A change that arrives while another is still fading waits for it to finish, so the sky never jumps.
public struct SkyFade: Equatable, Sendable {
    public struct Step: Equatable, Sendable {
        public var weather: CurrentWeather?
        public var start: Date
    }

    /// How long a change of weather takes.
    public static let seconds: TimeInterval = 6

    public private(set) var steps: [Step]

    public init(_ weather: CurrentWeather?, at date: Date = .distantPast) {
        steps = [Step(weather: weather, start: date)]
    }

    /// The newest weather, which the sky is showing or fading towards.
    public var weather: CurrentWeather? { steps.last?.weather }

    /// The weather changed at `date`.
    public mutating func change(to weather: CurrentWeather?, at date: Date) {
        guard let last = steps.last else {
            steps = [Step(weather: weather, start: date)]
            return
        }
        if last.weather?.condition == weather?.condition {
            // Same sky (the temperature, the place's name or the sunrise time moved): no fade.
            steps[steps.count - 1].weather = weather
            return
        }
        // The first step never fades in; a later one has to finish before the next begins.
        let earliest = steps.count > 1 ? last.start + Self.seconds : date
        steps.append(Step(weather: weather, start: max(date, earliest)))
        // A step is kept until the one after it has finished fading in.
        while steps.count > 1, steps[1].start + Self.seconds <= date { steps.removeFirst() }
    }

    /// True while a change is still fading in (or waiting its turn).
    public func isFading(at date: Date) -> Bool {
        guard let last = steps.last, steps.count > 1 else { return false }
        return date < last.start + Self.seconds
    }

    /// The weather's own looks that make up the sky at `date`, with how much of each shows: one while the sky is still, the
    /// old and the new while it changes. Clouds, rain and fog are drawn per look, so they fade instead of switching.
    public func parts(at date: Date, clock: Date? = nil, lat: Double?, lon: Double?) -> [(look: SkyLook, weight: Double)] {
        let clock = clock ?? date
        let index = steps.lastIndex { $0.start <= clock } ?? 0
        let current = Sky.look(at: date, weather: steps[index].weather, lat: lat, lon: lon)
        guard index > 0 else { return [(current, 1)] }
        let t = clock.timeIntervalSince(steps[index].start) / Self.seconds
        guard t < 1 else { return [(current, 1)] }
        let previous = Sky.look(at: date, weather: steps[index - 1].weather, lat: lat, lon: lon)
        let k = Sky.smooth(t)
        return [(previous, 1 - k), (current, k)]
    }

    /// The sky at `date`. `clock` is the real time the fade runs on, when the sun's time is held still (the demo's clock).
    public func look(at date: Date, clock: Date? = nil, lat: Double?, lon: Double?) -> SkyLook {
        let clock = clock ?? date
        let index = steps.lastIndex { $0.start <= clock } ?? 0
        let current = Sky.look(at: date, weather: steps[index].weather, lat: lat, lon: lon)
        guard index > 0 else { return current }
        let t = clock.timeIntervalSince(steps[index].start) / Self.seconds
        guard t < 1 else { return current }
        let previous = Sky.look(at: date, weather: steps[index - 1].weather, lat: lat, lon: lon)
        return previous.blended(to: current, Sky.smooth(t))
    }
}

// MARK: - The moon

public enum MoonPhase {
    /// A new moon NOCTIS can count from: 6 January 2000, 18:14 UTC.
    static let reference = Date(timeIntervalSince1970: 947_182_440)
    /// Days from one new moon to the next.
    public static let synodicMonth = 29.530588853

    /// Where the moon is in its month: 0 new, 0.25 first quarter, 0.5 full, 0.75 last quarter.
    public static func age(at date: Date) -> Double {
        let days = date.timeIntervalSince(reference) / 86_400
        let a = (days / synodicMonth).truncatingRemainder(dividingBy: 1)
        return a < 0 ? a + 1 : a
    }

    /// How much of the disc is lit, 0 to 1.
    public static func illumination(at date: Date) -> Double {
        (1 - cos(2 * .pi * age(at: date))) / 2
    }
}

// MARK: - The words on a page's sky

public enum StageWords {
    /// "in 15 min", "in 8 h 15 min", "in 18 h", "in 2 days": exact while it is close, rounded once it is far.
    public static func until(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes < 1 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 10 * 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "in \(h) h" : "in \(h) h \(m) min"
        }
        if minutes < 24 * 60 { return "in \(Int((Double(minutes) / 60).rounded())) h" }
        let days = Int((Double(minutes) / (24 * 60)).rounded())
        return days == 1 ? "in 1 day" : "in \(days) days"
    }

    /// "Today", "Tomorrow", or the day's name.
    public static func day(of date: Date, from now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Today" }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now), calendar.isDate(date, inSameDayAs: tomorrow) {
            return "Tomorrow"
        }
        let names = calendar.standaloneWeekdaySymbols
        return names[(calendar.component(.weekday, from: date) - 1) % names.count]
    }
}

/// The card at the bottom of Tonight: a two-part headline (what matters, then a quieter second half), up to two rows and
/// the one thing to do. Worked out here so every state is covered by a test.
public struct TonightPanel: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var label: String
        public var value: String
    }

    public var strong: String
    public var soft: String?
    public var rows: [Row]
    public var button: String

    /// How long before the alarm NOCTIS suggests going to bed.
    public static let sleepGoal: TimeInterval = 8 * 3600

    /// - Parameters:
    ///   - firstEvent: the first plan of the coming morning, already in words ("Microeconomics 8:30 AM").
    ///   - time: how the phone writes a time of day.
    public static func build(presentation: TonightPresentation, now: Date, alarmAt: Date?, firstEvent: String?,
                             weather: CurrentWeather?, linked: Bool, calendar: Calendar = .current,
                             time: (Date) -> String) -> TonightPanel {
        let action = buttonTitle(presentation.primaryAction)
        var rows: [Row] = []
        if let firstEvent {
            rows.append(Row(label: Words.isPastMidnight(now, calendar: calendar) ? "Today" : "Tomorrow", value: firstEvent))
        }
        let bedBy = alarmAt.map { $0.addingTimeInterval(-sleepGoal) }

        switch presentation.kind {
        case .activeTracking:
            return TonightPanel(strong: "Sleep well.", soft: "NOCTIS is keeping track of the night.", rows: rows, button: action)
        case .disconnected:
            if !linked {
                return TonightPanel(strong: "NOCTIS isn’t linked.", soft: "Link it to set your alarms.", rows: [], button: action)
            }
            return TonightPanel(strong: "NOCTIS is offline.", soft: "Its alarms still ring.", rows: rows, button: action)
        case .stale:
            return TonightPanel(strong: "Checking NOCTIS.", soft: "Your alarms aren’t confirmed yet.", rows: rows, button: action)
        case .noAlarm:
            return TonightPanel(strong: "No alarm set.", soft: "NOCTIS stays quiet in the morning.", rows: rows, button: action)
        case .morning:
            return TonightPanel(strong: "Good morning.", soft: weather.map(morningLine), rows: rows, button: action)
        case .evening:
            if let bedBy {
                let left = bedBy.timeIntervalSince(now)
                let value = left > 0 && left < 3 * 3600 ? "\(time(bedBy)) · \(StageWords.until(left))" : time(bedBy)
                rows.append(Row(label: "Bed by", value: value))
                if left <= 0 && left > -4 * 3600 {
                    return TonightPanel(strong: "Past bedtime.", soft: "Start sleep when you lie down.", rows: rows, button: action)
                }
                if left < 90 * 60 {
                    return TonightPanel(strong: "Time to wind down.", soft: nil, rows: rows, button: action)
                }
            }
            let hour = calendar.component(.hour, from: now)
            if hour >= 6 && hour < 17 {
                return TonightPanel(strong: daytimeLine(weather), soft: "NOCTIS is resting.", rows: rows, button: action)
            }
            return TonightPanel(strong: "Your alarm is set.", soft: "NOCTIS has it.", rows: rows, button: action)
        }
    }

    static func buttonTitle(_ action: TonightPrimaryAction) -> String {
        switch action {
        case .startSleep: return "Start sleep"
        case .returnToSleepMode: return "Back to the night"
        case .setAlarm: return "Set an alarm"
        case .refreshDevice: return "Try again"
        case .linkDevice: return "Link NOCTIS"
        case .reviewLastNight: return "See last night"
        }
    }

    static func daytimeLine(_ weather: CurrentWeather?) -> String {
        switch weather?.condition {
        case .fog: return "Foggy out."
        case .rain: return "Rainy day."
        case .storm: return "Stormy out."
        case .snow: return "Snow today."
        case .cloudy: return "Grey day."
        default: return "Quiet day."
        }
    }

    static func morningLine(_ weather: CurrentWeather) -> String {
        switch weather.condition {
        case .fog: return "Foggy, \(weather.temperature)°. Leave a bit early."
        case .rain, .storm: return "\(weather.condition.words), \(weather.temperature)°. Take a jacket."
        case .snow: return "Snow, \(weather.temperature)°. Go slowly."
        default: return "\(weather.condition.words) and \(weather.temperature)° in \(weather.place)."
        }
    }
}
