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
    /// "in 15 min", "in 8 h 15 min", "in 18 h": exact while it is close, rounded once it is far.
    public static func until(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes < 1 { return "now" }
        if minutes < 60 { return "in \(minutes) min" }
        if minutes < 10 * 60 {
            let h = minutes / 60, m = minutes % 60
            return m == 0 ? "in \(h) h" : "in \(h) h \(m) min"
        }
        return "in \(Int((Double(minutes) / 60).rounded())) h"
    }

    /// "7 h 4 min", "45 min", "8 h": how long something lasted.
    public static func length(_ seconds: TimeInterval) -> String {
        let minutes = Int((max(0, seconds) / 60).rounded())
        if minutes < 60 { return "\(minutes) min" }
        let h = minutes / 60, m = minutes % 60
        return m == 0 ? "\(h) h" : "\(h) h \(m) min"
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

    /// What the card's button does: the state's own action, or, by day and in the first minutes of the morning, the
    /// mockup's "Change wake time" and "Done".
    public enum Button: Equatable, Sendable {
        case primary
        case changeWakeTime
        case done
    }

    /// Last night, for the morning card: how long NOCTIS heard quiet sleep and when the night ended.
    public struct LastNight: Equatable, Sendable {
        public var slept: TimeInterval
        public var woke: Date
        public init(slept: TimeInterval, woke: Date) {
            self.slept = slept
            self.woke = woke
        }
    }

    public var strong: String
    public var soft: String?
    public var rows: [Row]
    public var button: String
    public var does: Button = .primary

    /// How long before the alarm NOCTIS suggests going to bed.
    public static let sleepGoal: TimeInterval = 8 * 3600
    /// How long after waking the card stays a good-morning card (unless Done is tapped sooner).
    public static let morningCard: TimeInterval = 40 * 60

    /// - Parameters:
    ///   - firstEvent: tomorrow's first plan, already in words ("Microeconomics · 8:30 AM").
    ///   - nextUp: today's next plan, in words ("Football · 5:30 PM"), and its short form ("Football at 5:30.").
    ///   - name: what NOCTIS calls the person, for "Good morning, Maya."
    ///   - lastNight: the night that just ended, for the morning card; nil once it was dismissed.
    ///   - lowSun: the sun is low in the late afternoon (the golden hour).
    ///   - time: how the phone writes a time of day.
    public static func build(presentation: TonightPresentation, now: Date, alarmAt: Date?, firstEvent: String?,
                             nextUp: (line: String, short: String)? = nil, name: String? = nil, lastNight: LastNight? = nil,
                             lowSun: Bool = false, weather: CurrentWeather?, linked: Bool,
                             calendar: Calendar = .current, time: (Date) -> String) -> TonightPanel {
        let action = buttonTitle(presentation.primaryAction)
        let comma = name.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.flatMap { $0.isEmpty ? nil : ", " + $0 } ?? ""
        var tomorrow: [Row] = []
        if let firstEvent { tomorrow.append(Row(label: "Tomorrow", value: firstEvent)) }
        let bedBy = alarmAt.map { $0.addingTimeInterval(-sleepGoal) }
        let hour = calendar.component(.hour, from: now)

        switch presentation.kind {
        case .activeTracking:
            return TonightPanel(strong: "Sleep well.", soft: "NOCTIS is keeping track of the night.", rows: tomorrow, button: action)
        case .disconnected:
            if !linked {
                return TonightPanel(strong: "NOCTIS isn’t linked.", soft: "Link it to set your alarms.", rows: [], button: action)
            }
            return TonightPanel(strong: "NOCTIS is offline.", soft: "Its alarms still ring.", rows: tomorrow, button: action)
        case .stale:
            return TonightPanel(strong: "Checking NOCTIS.", soft: "Your alarms aren’t confirmed yet.", rows: tomorrow, button: action)
        case .noAlarm:
            return TonightPanel(strong: "No alarm set.", soft: "NOCTIS stays quiet in the morning.", rows: tomorrow, button: action)
        case .morning, .evening:
            break
        }

        // The first minutes after waking: how the night went.
        if presentation.kind == .morning, let lastNight, now >= lastNight.woke.addingTimeInterval(-15 * 60),
           now < lastNight.woke.addingTimeInterval(morningCard) {
            var rows: [Row] = []
            if lastNight.slept >= 30 * 60 { rows.append(Row(label: "You slept", value: StageWords.length(lastNight.slept))) }
            rows.append(Row(label: "Woke gently at", value: time(lastNight.woke)))
            return TonightPanel(strong: "Good morning\(comma).", soft: nil, rows: rows, button: "Done", does: .done)
        }

        guard let bedBy else {
            return TonightPanel(strong: hour < 12 ? "Good morning\(comma)." : "Good evening\(comma).", soft: nil, rows: tomorrow,
                                button: action)
        }
        let left = bedBy.timeIntervalSince(now)
        let night = hour >= 17 || hour < 5

        // Late: the wake time matters now, not the bedtime.
        if left <= 0 && left > -4 * 3600 {
            var rows = tomorrow
            if let alarmAt { rows.append(Row(label: "Wake time", value: time(alarmAt))) }
            switch weather?.condition {
            case .storm: return TonightPanel(strong: "Stormy night.", soft: "Sleep well\(comma).", rows: rows, button: action)
            case .rain: return TonightPanel(strong: "Rainy night.", soft: "Sleep well\(comma).", rows: rows, button: action)
            case .snow: return TonightPanel(strong: "Snowy night.", soft: "Sleep well\(comma).", rows: rows, button: action)
            default: return TonightPanel(strong: "Past bedtime.", soft: "Start sleep when you lie down.", rows: rows, button: action)
            }
        }
        if left > 0 && left < 90 * 60 {
            let rows = tomorrow + [Row(label: "Bed by", value: "\(time(bedBy)) · \(StageWords.until(left))")]
            return TonightPanel(strong: "Time to wind down.", soft: nil, rows: rows, button: action)
        }
        let bedRow = Row(label: "Bed by", value: time(bedBy))
        if hour < 5 {
            return TonightPanel(strong: "Late night.", soft: "Start sleep when you lie down.", rows: tomorrow + [bedRow], button: action)
        }
        if night {
            return TonightPanel(strong: "Good evening\(comma).", soft: nil, rows: tomorrow + [bedRow], button: action)
        }

        // By day: what is next today, the bedtime, and the wake time to change.
        let rows = (nextUp.map { [Row(label: "Next up", value: $0.line)] } ?? tomorrow) + [bedRow]
        let (strong, soft) = daytime(weather?.condition, hour: hour, lowSun: lowSun, next: nextUp?.short, comma: comma)
        return TonightPanel(strong: strong, soft: soft, rows: rows, button: "Change wake time", does: .changeWakeTime)
    }

    /// The day's headline, as the mockup wrote it for each sky.
    static func daytime(_ c: SkyCondition?, hour: Int, lowSun: Bool, next: String?, comma: String) -> (String, String?) {
        let morning = hour < 12
        switch c {
        case .fog: return morning ? ("Foggy start.", "Leave a bit early.") : ("Foggy day.", next ?? "Take it slow out there.")
        case .snow: return (morning ? "Snowy morning." : "Snowy day.", "Wrap up warm.")
        case .rain: return (morning ? "Rainy morning." : "Rainy afternoon.", next ?? "Take a jacket.")
        case .storm: return ("Stormy out.", next ?? "A good day to stay in.")
        case .cloudy: return (morning ? "Grey morning." : "Grey afternoon.", next ?? "NOCTIS is resting.")
        default:
            if morning { return ("Enjoy your day\(comma).", nil) }
            if lowSun { return ("Golden hour.", next ?? "NOCTIS is resting.") }
            return ("Quiet day.", "NOCTIS is resting.")
        }
    }

    static func buttonTitle(_ action: TonightPrimaryAction) -> String {
        switch action {
        case .startSleep: return "Start sleep"
        case .returnToSleepMode: return "Back to the night"
        case .setAlarm: return "Set an alarm"
        case .refreshDevice: return "Refresh NOCTIS"
        case .linkDevice: return "Link NOCTIS"
        case .reviewLastNight: return "See last night"
        }
    }
}
