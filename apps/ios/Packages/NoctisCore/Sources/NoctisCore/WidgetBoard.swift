import Foundation

// MARK: - What the widgets show

/// Everything the widgets draw, written by the app into the shared App Group and read by the widget extension. The app works
/// the words out ahead for the next hours (`moments`), with the same rules as the Tonight page, so a widget always says what
/// the app would say at that time, even while the app is closed.
public struct WidgetBoard: Codable, Equatable, Sendable {
    public static let storageKey = "noctis.widgetBoard.v1"
    /// How far ahead the app writes the words, and how often.
    public static let horizon: TimeInterval = 24 * 3600
    public static let step: TimeInterval = 15 * 60

    public var savedAt: Date
    public var linked: Bool
    /// The next ring NOCTIS confirmed, if any.
    public var alarmAt: Date?
    /// When the owner should be in bed: the alarm less the sleep goal.
    public var bedtime: Date?
    /// Tomorrow's first plan, in words ("Microeconomics 8:30 AM").
    public var firstEvent: String?
    public var weather: WidgetWeather?
    public var latitude: Double?
    public var longitude: Double?
    public var lastNight: WidgetNight?
    public var moments: [WidgetMoment]
    /// The alarms NOCTIS last had, so a repeating one can still be shown, as old news, after a day without the app.
    /// Boards from older versions of the app don't have them.
    public var alarms: [DeviceAlarm]?

    public init(savedAt: Date, linked: Bool, alarmAt: Date? = nil, bedtime: Date? = nil, firstEvent: String? = nil,
                weather: WidgetWeather? = nil, latitude: Double? = nil, longitude: Double? = nil,
                lastNight: WidgetNight? = nil, moments: [WidgetMoment] = [], alarms: [DeviceAlarm]? = nil) {
        self.alarms = alarms
        self.savedAt = savedAt
        self.linked = linked
        self.alarmAt = alarmAt
        self.bedtime = bedtime
        self.firstEvent = firstEvent
        self.weather = weather
        self.latitude = latitude
        self.longitude = longitude
        self.lastNight = lastNight
        self.moments = moments
    }

    /// The words for `date`: the last moment at or before it. Nil before the first moment and once the moments run out
    /// (more than one step after the last), so a widget never shows words from a day ago.
    public func moment(at date: Date) -> WidgetMoment? {
        guard let index = moments.lastIndex(where: { $0.at <= date }) else { return nil }
        let found = moments[index]
        if index == moments.count - 1 && date.timeIntervalSince(found.at) > Self.step { return nil }
        return found
    }

    /// The times a widget should redraw itself between `now` and `end`: every moment, starting with now.
    public func timelineDates(from now: Date, until end: Date) -> [Date] {
        var dates = [now]
        for m in moments where m.at > now && m.at <= end { dates.append(m.at) }
        return dates
    }

    /// How long the weather is still called the weather now.
    public static let weatherLasts: TimeInterval = 3 * 3600

    /// The weather, nil once it is too old to stand for the weather at `date`.
    public func freshWeather(at date: Date) -> WidgetWeather? {
        date.timeIntervalSince(savedAt) <= Self.weatherLasts ? weather : nil
    }

    /// The weather to show at `date`: one the widget fetched for this place since the app wrote the board, else the app's own.
    public func freshWeather(at date: Date, fetched: WidgetForecast?) -> WidgetWeather? {
        if let fetched, fetched.fetchedAt > savedAt, fetched.latitude == latitude, fetched.longitude == longitude,
           date.timeIntervalSince(fetched.fetchedAt) <= Self.weatherLasts {
            return fetched.weather
        }
        return freshWeather(at: date)
    }

    /// The next ring of a repeating alarm NOCTIS last had. Old news: never to be called set.
    public func lastKnownRepeat(after date: Date, calendar: Calendar = .current) -> Date? {
        (alarms ?? []).filter { !$0.days.isEmpty }.compactMap { $0.next(after: date, calendar: calendar) }.min()
    }

    public func encoded() -> Data? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        return try? encoder.encode(self)
    }

    public static func decode(_ data: Data?) -> WidgetBoard? {
        guard let data else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetBoard.self, from: data)
    }
}

/// The alarm a widget shows. One rule for all of them: NOCTIS rings its alarms whether or not the phone checks, so its last word
/// holds for as far ahead as the app worked out. After that, or when NOCTIS was offline at the last check, a widget says so.
public enum WidgetAlarm: Equatable, Sendable {
    /// It rings then. When the word is not `trusted`, that is only the last thing known.
    case at(Date, trusted: Bool)
    /// NOCTIS has no alarm.
    case off
    case unknown

    public var date: Date? { if case .at(let date, _) = self { return date } else { return nil } }

    /// Whether NOCTIS's last word still holds at `date`.
    public static func holds(_ snapshot: NextAlarmSnapshot, at date: Date) -> Bool {
        guard snapshot.linked, !snapshot.offlineAtLastCheck, let confirmed = snapshot.confirmedAt else { return false }
        return date.timeIntervalSince(confirmed) <= WidgetBoard.horizon
    }

    /// The next ring after `date`: the one NOCTIS confirmed, and once that has rung, the one the app worked out to come after it.
    public static func next(after date: Date, snapshot: NextAlarmSnapshot, board: WidgetBoard?) -> WidgetAlarm {
        guard snapshot.linked else { return .unknown }
        let trusted = holds(snapshot, at: date)
        if let at = snapshot.nextRingAt, at > date { return .at(at, trusted: trusted) }
        guard trusted else {
            // NOCTIS rings a repeating alarm whether or not the phone looks. A board written before NOCTIS's last word may
            // hold an alarm that has since gone, so it doesn't count.
            guard let rang = snapshot.nextRingAt, let confirmed = snapshot.confirmedAt, let board, board.savedAt >= confirmed,
                  let at = board.lastKnownRepeat(after: max(date, rang)) else { return .unknown }
            return .at(at, trusted: false)
        }
        guard snapshot.nextRingAt != nil else { return .off }
        guard let board, board.moment(at: date) != nil else { return .unknown }
        let rings = board.moments.compactMap(\.alarmAt)
        if let at = rings.first(where: { $0 > date }) { return .at(at, trusted: true) }
        // A board from an older app doesn't say when its alarms ring.
        return rings.isEmpty && board.alarmAt != nil ? .unknown : .off
    }
}

/// A forecast the widget fetched by itself for the saved place, kept beside the app's board.
public struct WidgetForecast: Codable, Equatable, Sendable {
    public static let storageKey = "noctis.widgetForecast.v1"

    public var fetchedAt: Date
    public var latitude: Double
    public var longitude: Double
    public var weather: WidgetWeather

    public init(fetchedAt: Date, latitude: Double, longitude: Double, weather: WidgetWeather) {
        self.fetchedAt = fetchedAt
        self.latitude = latitude
        self.longitude = longitude
        self.weather = weather
    }
}

/// The weather the app last had, enough to draw the sky and say it in words.
public struct WidgetWeather: Codable, Equatable, Sendable {
    public var place: String
    public var condition: SkyCondition
    public var temperature: Int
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

    public init(_ weather: CurrentWeather) {
        self.init(place: weather.place, condition: weather.condition, temperature: weather.temperature,
                  sunrise: weather.sunrise, sunset: weather.sunset, nextSunrise: weather.nextSunrise)
    }

    public var current: CurrentWeather {
        CurrentWeather(place: place, condition: condition, temperature: temperature, sunrise: sunrise, sunset: sunset,
                       nextSunrise: nextSunrise)
    }

    /// "Rain, 14°".
    public var short: String { "\(condition.words), \(temperature)°" }

    /// The next sun event after `date`, in words: "Sunset 4:55 PM" in the day, "Sunrise 7:02 AM" at night.
    public func sunLine(at date: Date, time: (Date) -> String) -> String? {
        if let sunset, date < sunset, let sunrise, date >= sunrise { return "Sunset \(time(sunset))" }
        if let sunrise, date < sunrise { return "Sunrise \(time(sunrise))" }
        if let nextSunrise, date < nextSunrise { return "Sunrise \(time(nextSunrise))" }
        return nil
    }

    /// What the weather means for the owner, in a few words, for the small weather widget.
    public var advice: String {
        switch condition {
        case .clear: return "Clear skies"
        case .partlyCloudy: return "Some cloud"
        case .cloudy: return "Grey all day"
        case .fog: return "Foggy. Leave early"
        case .rain: return "Rain. Take a jacket"
        case .storm: return "Storms. Stay in"
        case .snow: return "Snow. Go slowly"
        }
    }
}

/// Last night, as the Sleep page tells it.
public struct WidgetNight: Codable, Equatable, Sendable {
    public var start: Date
    public var end: Date
    /// Estimated sleep when NOCTIS could tell, the quiet time in the room otherwise.
    public var rest: TimeInterval
    public var weekAverage: TimeInterval?
    /// How deep the night was, start to end, from awake (low) to 1 (deep), estimated from room sound; 0 where nothing was
    /// recorded. Up to 48 values, none when the night could not be read.
    public var levels: [Double]
    /// How it went in a few words, as the Sleep page says it.
    public var headline: String?
    /// Estimated deep sleep.
    public var deep: TimeInterval?

    public init(start: Date, end: Date, rest: TimeInterval, weekAverage: TimeInterval? = nil, levels: [Double] = [],
                headline: String? = nil, deep: TimeInterval? = nil) {
        self.headline = headline
        self.deep = deep
        self.start = start
        self.end = end
        self.rest = rest
        self.weekAverage = weekAverage
        self.levels = levels
    }

    /// "Longer than your week." and the like, the same words as the Sleep page.
    public var comparison: String? {
        guard let weekAverage, weekAverage > 0 else { return nil }
        let difference = rest - weekAverage
        if difference > 20 * 60 { return "Longer than your week." }
        if difference < -20 * 60 { return "Shorter than your week." }
        return "About your usual."
    }

    /// The face that goes with the night: happy after a good one, sad after a short one.
    public var mood: WidgetMood {
        if rest >= 7 * 3600 { return .happy }
        if rest < 6 * 3600 { return .sad }
        return .open
    }

    /// Awake is low, but not the ground: that is where nothing was recorded.
    static let awakeHeight = 0.14

    /// The kinds of sleep as heights, bed to morning: awake is low, deep sleep the peak, and time NOCTIS missed is flat ground.
    /// Smoothed a little, so a glance reads it as one range of mountains.
    public static func ridge(_ stages: [SleepStage?], count: Int = 48) -> [Double] {
        let heights = bars(stages.map { stage in
            stage.map { awakeHeight + (1 - awakeHeight) * Double($0.depth) / 3 } ?? 0
        }, count: count)
        return heights.indices.map { i in
            let a = heights[max(0, i - 1)], b = heights[i], c = heights[min(heights.count - 1, i + 1)]
            return a * 0.25 + b * 0.5 + c * 0.25
        }
    }

    /// Squeezes any number of readings into `count` bars, each the average of its share.
    public static func bars(_ values: [Double], count: Int) -> [Double] {
        guard !values.isEmpty, count > 0 else { return [] }
        if values.count <= count { return values.map { min(max($0, 0), 1) } }
        return (0..<count).map { i in
            let from = i * values.count / count
            let to = max(from + 1, (i + 1) * values.count / count)
            let part = values[from..<min(to, values.count)]
            return min(max(part.reduce(0, +) / Double(part.count), 0), 1)
        }
    }
}

/// NOCTIS's face in a widget. Each has its own picture, drawn by the app.
public enum WidgetMood: String, Codable, CaseIterable, Sendable {
    case open, sleepy, closed, happy, sad
}

/// Where a widget's tap or button goes in the app.
public enum WidgetLink: String, Codable, CaseIterable, Sendable {
    case tonight, sleep, device, startSleep = "start-sleep", wakeTime = "wake-time", refresh

    public static let scheme = "noctis"

    public var url: URL { URL(string: "\(Self.scheme)://\(rawValue)")! }

    public init?(url: URL) {
        guard url.scheme == Self.scheme, let host = url.host, let link = WidgetLink(rawValue: host) else { return nil }
        self = link
    }
}

/// The words a widget shows at one moment.
public struct WidgetMoment: Codable, Equatable, Sendable {
    public struct Row: Codable, Equatable, Sendable {
        public var label: String
        public var value: String
        public init(label: String, value: String) {
            self.label = label
            self.value = value
        }
    }

    public var at: Date
    /// The big number: the next alarm, or the time when there is none.
    public var numerals: String
    /// The short line above it: "Next alarm · Tomorrow", "Tracking since 11:05 PM".
    public var caption: String
    public var strong: String
    public var soft: String?
    public var rows: [Row]
    public var button: String
    public var action: WidgetLink
    public var mood: WidgetMood
    /// True when a countdown to the alarm makes sense to show.
    public var countsDown: Bool
    /// The next ring after this moment. Boards from older versions of the app don't have it.
    public var alarmAt: Date?
    /// "No alarm tomorrow", when there is a plan that morning and the next alarm only rings later.
    public var gap: String?

    public init(at: Date, numerals: String, caption: String, strong: String, soft: String? = nil, rows: [Row] = [],
                button: String, action: WidgetLink, mood: WidgetMood, countsDown: Bool, alarmAt: Date? = nil) {
        self.alarmAt = alarmAt
        self.at = at
        self.numerals = numerals
        self.caption = caption
        self.strong = strong
        self.soft = soft
        self.rows = rows
        self.button = button
        self.action = action
        self.mood = mood
        self.countsDown = countsDown
    }
}

// MARK: - The app's side

public extension WidgetMoment {
    /// Where the card's button goes.
    static func link(for action: TonightPrimaryAction) -> WidgetLink {
        switch action {
        case .startSleep, .returnToSleepMode: return .startSleep
        case .setAlarm: return .wakeTime
        case .refreshDevice: return .refresh
        case .linkDevice: return .device
        case .reviewLastNight: return .sleep
        }
    }

    /// NOCTIS's face for a Tonight state, the way the Tonight page picks it (looking about becomes open eyes).
    static func mood(for kind: TonightStateKind, untilAlarm: TimeInterval?, condition: SkyCondition?) -> WidgetMood {
        switch kind {
        case .activeTracking: return .closed
        case .disconnected: return .sad
        case .stale, .noAlarm: return .open
        case .morning: return .happy
        case .evening:
            if let untilAlarm, untilAlarm < TonightPanel.sleepGoal { return .sleepy }
            switch condition {
            case .fog: return .sleepy
            case .snow: return .happy
            default: return .open
            }
        }
    }
}

/// The pictures of the world the app draws for the widgets: the lake with NOCTIS in it for every hour of the day, and last night's
/// mountains. A page unit is half a point.
public enum WidgetScene {
    public enum Size: String, CaseIterable, Sendable {
        case small, medium, large

        /// In points, on the phones most people have. The system's own size is a little either side of it.
        public var points: (width: Double, height: Double) {
            switch self {
            case .small: return (170, 170)
            case .medium: return (364, 170)
            case .large: return (364, 382)
            }
        }
    }

    public static let folder = "WidgetScenes"
    public static func hour(_ size: Size, _ hour: Int) -> String { "lake-\(size.rawValue)-\(hour).jpg" }
    public static func night(_ size: Size) -> String { "night-\(size.rawValue).jpg" }
}

// MARK: - Working the words out ahead

/// Writes the widgets' words for the coming hours with the Tonight page's own rules. The app hands over what it knows now;
/// each moment asks the same questions the Tonight page would ask at that time.
public enum WidgetPlanner {
    public struct Inputs {
        public var linked: Bool
        public var reach: Reach
        public var boardOffline: Bool
        public var bedside: Bool
        public var isTracking: Bool
        public var trackingStarted: Date?
        public var alarms: [DeviceAlarm]?
        public var latestNight: SleepNight?
        public var weather: CurrentWeather?
        /// The first plan of the coming morning as seen from that time, in words.
        public var firstEvent: (Date) -> String?
        /// A time of day the way the phone writes it ("6:45 AM").
        public var time: (Date) -> String
        /// The big numbers: a time without AM or PM ("6:45").
        public var clock: (Date) -> String

        public init(linked: Bool, reach: Reach, boardOffline: Bool, bedside: Bool, isTracking: Bool, trackingStarted: Date?,
                    alarms: [DeviceAlarm]?, latestNight: SleepNight?, weather: CurrentWeather?,
                    firstEvent: @escaping (Date) -> String?, time: @escaping (Date) -> String,
                    clock: @escaping (Date) -> String) {
            self.linked = linked
            self.reach = reach
            self.boardOffline = boardOffline
            self.bedside = bedside
            self.isTracking = isTracking
            self.trackingStarted = trackingStarted
            self.alarms = alarms
            self.latestNight = latestNight
            self.weather = weather
            self.firstEvent = firstEvent
            self.time = time
            self.clock = clock
        }
    }

    public static func moments(from now: Date, horizon: TimeInterval = WidgetBoard.horizon,
                               step: TimeInterval = WidgetBoard.step, inputs: Inputs,
                               calendar: Calendar = .current) -> [WidgetMoment] {
        // The night being tracked ends when its alarm rings.
        let trackingUntil: Date? = inputs.isTracking
            ? inputs.alarms.flatMap { DeviceAlarm.nextRing($0, after: now, calendar: calendar)?.at }
            : nil
        // An alarm for one time only is gone once it has rung.
        let once = (inputs.alarms ?? []).filter(\.days.isEmpty).reduce(into: [String: Date]()) {
            $0[$1.id] = $1.next(after: now, calendar: calendar)
        }
        var result: [WidgetMoment] = []
        var t = now
        while t <= now.addingTimeInterval(horizon) {
            var inputs = inputs
            inputs.alarms = inputs.alarms?.filter { alarm in once[alarm.id].map { t < $0 } ?? true }
            result.append(moment(at: t, inputs: inputs, trackingUntil: trackingUntil, calendar: calendar))
            t = t.addingTimeInterval(step)
        }
        return result
    }

    static func moment(at t: Date, inputs: Inputs, trackingUntil: Date?, calendar: Calendar) -> WidgetMoment {
        let next = inputs.alarms.flatMap { DeviceAlarm.nextRing($0, after: t, calendar: calendar) }
        let tracking = inputs.isTracking && (trackingUntil.map { t < $0 } ?? true)
        // Ahead of time the widget trusts the last word from NOCTIS: its alarms ring whether or not the phone checks.
        let reach: Reach = inputs.reach == .checking ? .online : inputs.reach
        let presentation = TonightPresentation.build(
            now: t, linked: inputs.linked, reach: reach, boardOffline: inputs.boardOffline, bedside: inputs.bedside,
            isTracking: tracking, trackingStarted: tracking ? inputs.trackingStarted : nil, nextAlarm: next,
            alarmsLoaded: inputs.alarms != nil, confirmedAt: t, hasPendingChanges: false, latestNight: inputs.latestNight,
            calendar: calendar)
        let panel = TonightPanel.build(presentation: presentation, now: t, alarmAt: next?.at, firstEvent: inputs.firstEvent(t),
                                       weather: inputs.weather, linked: inputs.linked, calendar: calendar, time: inputs.time)

        let caption: String
        if presentation.kind == .activeTracking, let started = inputs.trackingStarted {
            caption = "Tracking since \(inputs.time(started))"
        } else if let next {
            caption = "Next alarm · \(StageWords.day(of: next.at, from: t, calendar: calendar))"
        } else {
            // The numbers are the clock then, so the line above is the date; the card says why there is no alarm.
            caption = t.formatted(Date.FormatStyle(date: .omitted, time: .omitted).weekday(.wide).month(.wide).day()
                .locale(calendar.locale ?? .current))
        }
        let mood = WidgetMoment.mood(for: presentation.kind, untilAlarm: next.map { $0.at.timeIntervalSince(t) },
                                     condition: inputs.weather?.condition)
        var result = WidgetMoment(
            at: t, numerals: inputs.clock(next?.at ?? t), caption: caption, strong: panel.strong, soft: panel.soft,
            rows: panel.rows.map { WidgetMoment.Row(label: $0.label, value: $0.value) }, button: panel.button,
            action: WidgetMoment.link(for: presentation.primaryAction), mood: mood,
            countsDown: next != nil && presentation.kind != .activeTracking, alarmAt: next?.at)
        // The coming morning is tomorrow's, or today's for someone still up after midnight.
        let pastMidnight = Words.isPastMidnight(t, calendar: calendar), today = calendar.startOfDay(for: t)
        if presentation.kind == .evening, let next, inputs.firstEvent(t) != nil,
           let after = calendar.date(byAdding: .day, value: pastMidnight ? 1 : 2, to: today), next.at >= after {
            result.gap = pastMidnight ? "No alarm today" : "No alarm tomorrow"
            result.button = "Set alarm"
            result.action = .wakeTime
        }
        return result
    }
}
