import Foundation

/// NOCTIS stores alarms, evaluates wake windows and rings independently of the phone.
///
/// On the wire (op `alarms`, and `alarms` in NOCTIS's state): `{"id": "a1", "time": "06:30", "days": [1, 2, 3, 4, 5],
/// "window": 30, "on": true}`. Days count from Monday (1) to Sunday (7); no days means once, at the next 06:30 or `date`.
public struct DeviceAlarm: Codable, Equatable, Hashable, Sendable, Identifiable {
    public var id: String
    public var hour: Int
    public var minute: Int
    /// The days it rings, 1 Monday to 7 Sunday, in order. Empty: once.
    public var days: [Int]
    /// Minutes before the time in which a light moment may wake you. 0: exactly at the time.
    public var window: Int
    public var on: Bool
    public var date: String?
    public var omit: String?
    public var zone: String?
    public var tone: Int?
    /// A composed melody (4...12) reported by NOCTIS or explicitly chosen for NOCTIS. Kept separate from `tone` (0...3)
    /// so local phone preview assumptions stay intact while the full 13-sound library works seamlessly.
    public var melodyTone: Int?
    public var sunrise: Int?
    public var volume: Int?

    public static let tones = ["Chimes", "Birds", "Rain", "Waves"]
    public static let allTones = [
        "Chimes", "Birds", "Rain", "Waves",
        "First Light", "Porcelain Waltz", "East Window", "Orbit",
        "Daybreak Run", "Terracotta", "Open Road", "River Lanterns", "Amber Courtyard",
    ]
    public static let lights = [0, 5, 10, 20]
    public static let windows = [0, 10, 20, 30, 45]
    public static let limit = 8

    /// Effective tone index (0...12) if known.
    public var effectiveTone: Int? { tone ?? melodyTone }

    /// Display name for the alarm's sound, or nil when unknown.
    public var toneDisplayName: String? {
        guard let idx = effectiveTone, Self.allTones.indices.contains(idx) else { return nil }
        return Self.allTones[idx]
    }

    public init(
        id: String = "a" + String(UInt32.random(in: 1...UInt32.max), radix: 36),
        hour: Int = 7,
        minute: Int = 0,
        days: [Int] = [1, 2, 3, 4, 5],
        window: Int = 30,
        on: Bool = true,
        date: String? = nil,
        omit: String? = nil,
        zone: String? = nil,
        tone: Int? = nil,
        melodyTone: Int? = nil,
        sunrise: Int? = nil,
        volume: Int? = nil
    ) {
        self.id = id
        self.hour = min(max(hour, 0), 23)
        self.minute = min(max(minute, 0), 59)
        self.days = Array(Set(days.filter { (1...7).contains($0) })).sorted()
        let clampedWindow = min(max(window, 0), 45)
        self.window = Self.windows.contains(clampedWindow)
            ? clampedWindow
            : (Self.windows.min(by: { abs($0 - clampedWindow) < abs($1 - clampedWindow) }) ?? 0)
        self.on = on
        self.date = date
        self.omit = omit
        self.zone = zone
        self.tone = tone.flatMap { Self.tones.indices.contains($0) ? $0 : nil }
        self.melodyTone = melodyTone.flatMap { ($0 >= Self.tones.count && $0 < Self.allTones.count) ? $0 : nil }
        self.sunrise = sunrise.flatMap { Self.lights.contains($0) ? $0 : nil }
        self.volume = volume.map { min(max($0, 0), 100) }
    }

    public init?(json j: JSON) {
        let parts = j["time"].stringValue.split(separator: ":")
        guard j["id"].string?.isEmpty == false, parts.count == 2, let h = Int(parts[0]), let m = Int(parts[1]),
              (0...23).contains(h), (0...59).contains(m) else { return nil }
        let rawTone = j["tone"].int
        let toneVal = rawTone.flatMap { Self.tones.indices.contains($0) ? $0 : nil }
        let melodyVal = rawTone.flatMap { ($0 >= Self.tones.count && $0 < Self.allTones.count) ? $0 : nil }
        let sunriseVal = j["light"].int.flatMap { Self.lights.contains($0) ? $0 : nil }
        let volumeVal = j["volume"].int.map { min(max($0, 0), 100) }
        self.init(
            id: j["id"].stringValue,
            hour: h,
            minute: m,
            days: j["days"].arrayValue.compactMap(\.int),
            window: j["window"].int ?? 0,
            on: j["on"].bool ?? true,
            date: j["date"].string,
            omit: j["omit"].string,
            zone: j["zone"].string?.trimmingCharacters(in: .whitespacesAndNewlines).nilIfEmpty,
            tone: toneVal,
            melodyTone: melodyVal,
            sunrise: sunriseVal,
            volume: volumeVal
        )
    }

    public var json: JSON {
        var fields: [String: JSON] = [
            "id": .string(id),
            "time": .string(String(format: "%02d:%02d", hour, minute)),
            "days": .array(days.map { .number(Double($0)) }),
            "window": .number(Double(window)),
            "on": .bool(on),
        ]
        if days.isEmpty, let date, date.count == 8 {
            fields["date"] = .string(date)
            if let intDate = Int(date) { fields["targetDate"] = .number(Double(intDate)) }
        }
        if let omit, omit.count == 8 { fields["omit"] = .string(omit) }
        if let zone, !zone.isEmpty { fields["zone"] = .string(zone) }
        if let tone { fields["tone"] = .number(Double(tone)) }
        else if let melodyTone, explicitMelody { fields["tone"] = .number(Double(melodyTone)) }
        if let sunrise { fields["light"] = .number(Double(sunrise)) }
        if let volume { fields["volume"] = .number(Double(volume)) }
        return .object(fields)
    }

    /// True only when the user explicitly chose a composed melody (4...12) in the app editor.
    /// Keeps `json["tone"]` omitted for clock-only sounds during pure time edits.
    public var explicitMelody: Bool = false

    private enum CodingKeys: String, CodingKey {
        case id, hour, minute, days, window, on, date, omit, zone, tone, melodyTone, sunrise, volume, explicitMelody
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.init(
            id: try c.decode(String.self, forKey: .id),
            hour: try c.decode(Int.self, forKey: .hour),
            minute: try c.decode(Int.self, forKey: .minute),
            days: try c.decodeIfPresent([Int].self, forKey: .days) ?? [],
            window: try c.decodeIfPresent(Int.self, forKey: .window) ?? 0,
            on: try c.decodeIfPresent(Bool.self, forKey: .on) ?? true,
            date: try c.decodeIfPresent(String.self, forKey: .date),
            omit: try c.decodeIfPresent(String.self, forKey: .omit),
            zone: try c.decodeIfPresent(String.self, forKey: .zone),
            tone: try c.decodeIfPresent(Int.self, forKey: .tone),
            melodyTone: try c.decodeIfPresent(Int.self, forKey: .melodyTone),
            sunrise: try c.decodeIfPresent(Int.self, forKey: .sunrise),
            volume: try c.decodeIfPresent(Int.self, forKey: .volume)
        )
        self.explicitMelody = try c.decodeIfPresent(Bool.self, forKey: .explicitMelody) ?? false
    }

    public static func == (lhs: DeviceAlarm, rhs: DeviceAlarm) -> Bool {
        lhs.id == rhs.id && lhs.hour == rhs.hour && lhs.minute == rhs.minute &&
        lhs.days == rhs.days && lhs.window == rhs.window && lhs.on == rhs.on &&
        lhs.date == rhs.date && lhs.omit == rhs.omit && lhs.zone == rhs.zone &&
        lhs.tone == rhs.tone && lhs.melodyTone == rhs.melodyTone &&
        lhs.sunrise == rhs.sunrise && lhs.volume == rhs.volume &&
        lhs.explicitMelody == rhs.explicitMelody
    }

    public func hash(into hasher: inout Hasher) {
        hasher.combine(id); hasher.combine(hour); hasher.combine(minute)
        hasher.combine(days); hasher.combine(window); hasher.combine(on)
        hasher.combine(date); hasher.combine(omit); hasher.combine(zone)
        hasher.combine(tone); hasher.combine(melodyTone)
        hasher.combine(sunrise); hasher.combine(volume)
        hasher.combine(explicitMelody)
    }

    public static func list(_ j: JSON) -> [DeviceAlarm] {
        j.arrayValue.compactMap(DeviceAlarm.init(json:))
    }

    // MARK: When

    /// Alarm dates are written and read in the Gregorian calendar, in the zone of the clock, whatever calendar the phone shows.
    public func resolvedCalendar(_ calendar: Calendar = .current) -> Calendar {
        var cal = calendar.gregorian
        if let zone, let tz = TimeZone(identifier: zone) { cal.timeZone = tz }
        return cal
    }

    public static func dateKey(for date: Date, calendar: Calendar) -> String {
        let calendar = calendar.gregorian
        return String(
            format: "%04d%02d%02d",
            calendar.component(.year, from: date),
            calendar.component(.month, from: date),
            calendar.component(.day, from: date)
        )
    }

    public func oneOffDate(calendar: Calendar = .current) -> Date? {
        guard days.isEmpty, let date, date.count == 8 else { return nil }
        let cal = resolvedCalendar(calendar)
        let parts = DateComponents(
            year: Int(date.prefix(4)),
            month: Int(date.dropFirst(4).prefix(2)),
            day: Int(date.suffix(2)),
            hour: hour,
            minute: minute
        )
        return cal.date(from: parts)
    }

    public mutating func setOneOffDate(_ target: Date, calendar: Calendar = .current) {
        let cal = resolvedCalendar(calendar)
        days = []
        date = Self.dateKey(for: target, calendar: cal)
    }

    /// The same alarm, able to ring: one whose single date has passed moves to the next time the clock shows its hour. NOCTIS
    /// refuses a date that is over. Every other alarm comes back as it is.
    public func movedOn(after now: Date, calendar: Calendar = .current) -> DeviceAlarm {
        guard let at = oneOffDate(calendar: calendar), at <= now else { return self }
        var copy = self
        copy.date = nil
        guard let key = copy.nextOccurrenceDateKey(after: now, calendar: calendar) else { return self }
        copy.date = key
        copy.omit = nil
        return copy
    }

    /// Whether NOCTIS can skip this alarm once. It skips one ring at a time, only the very next one, and only of an alarm that
    /// repeats.
    public func canSkip(among alarms: [DeviceAlarm], after now: Date, calendar: Calendar = .current) -> Bool {
        guard on, !days.isEmpty else { return false }
        var mine = self
        mine.omit = nil
        guard let at = mine.next(after: now, calendar: calendar) else { return false }
        let others = alarms.filter { $0.id != id && $0.on }
        guard !others.contains(where: { $0.isSkipped(after: now, calendar: calendar) }) else { return false }
        guard let first = Self.nextRing(others, after: now, calendar: calendar) else { return true }
        return at < first.at
    }

    /// True while the next ring of this alarm is the one being skipped.
    public func isSkipped(after now: Date, calendar: Calendar = .current) -> Bool {
        guard on, let omit else { return false }
        return omit == nextOccurrenceDateKey(after: now, calendar: calendar)
    }

    /// Whether NOCTIS answered with this alarm. It fills in the date of an alarm that rings once, has no light to wake with, and
    /// forgets a skip whose day is over, so none of those make it a different alarm.
    func isConfirmed(by answer: DeviceAlarm, now: Date) -> Bool {
        answer.id == id && answer.hour == hour && answer.minute == minute &&
            answer.days == days && answer.on == on && answer.window == window &&
            (date == nil || answer.date == date) &&
            (answer.omit == omit || (answer.omit == nil && !isSkipped(after: now))) &&
            (tone == nil || answer.tone == tone) &&
            (!explicitMelody || melodyTone == nil || answer.melodyTone == melodyTone) &&
            (volume == nil || answer.volume == volume)
    }

    /// The `YYYYMMDD` key for the next scheduled occurrence (ignoring `omit`), so the editor can toggle Skip Once.
    public func nextOccurrenceDateKey(after now: Date, calendar: Calendar = .current) -> String? {
        var copy = self
        copy.on = true
        copy.omit = nil
        guard let nextAt = copy.next(after: now, calendar: calendar) else { return nil }
        return Self.dateKey(for: nextAt, calendar: resolvedCalendar(calendar))
    }

    /// The next time it rings after a moment, nil when it is off or skipped.
    public func next(after now: Date, calendar: Calendar = .current) -> Date? {
        guard on else { return nil }
        let calendar = resolvedCalendar(calendar)
        let today = calendar.startOfDay(for: now)
        if days.isEmpty, let date, date.count == 8 {
            if omit == date { return nil }
            let parts = DateComponents(
                year: Int(date.prefix(4)),
                month: Int(date.dropFirst(4).prefix(2)),
                day: Int(date.suffix(2)),
                hour: hour,
                minute: minute
            )
            guard let at = calendar.date(from: parts), at > now else { return nil }
            return at
        }
        for ahead in 0...14 {
            guard let day = calendar.date(byAdding: .day, value: ahead, to: today),
                  let at = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day), at > now else { continue }
            if let omit {
                let key = Self.dateKey(for: day, calendar: calendar)
                if key == omit { continue }
            }
            if days.isEmpty || days.contains(Self.mondayFirst(calendar.component(.weekday, from: day))) { return at }
        }
        return nil
    }

    public static func nextRing(_ alarms: [DeviceAlarm], after now: Date, calendar: Calendar = .current) -> (alarm: DeviceAlarm, at: Date)? {
        alarms.compactMap { a in a.next(after: now, calendar: calendar).map { (a, $0) } }.min { $0.1 < $1.1 }
    }

    static func mondayFirst(_ weekday: Int) -> Int { weekday == 1 ? 7 : weekday - 1 }

    /// Formats a `YYYYMMDD` alarm date key as plain words ("Today", "Tomorrow", or "Mon 14 Dec").
    public static func friendlyDateKey(_ key: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        guard key.count == 8 else { return key }
        let iso = "\(key.prefix(4))-\(key.dropFirst(4).prefix(2))-\(key.suffix(2))"
        return Words.dayLabel(iso, now: now, calendar: calendar)
    }

    public var daysText: String {
        switch days {
        case []:
            if let date, date.count == 8 {
                return Self.friendlyDateKey(date, calendar: resolvedCalendar())
            }
            return "Once"
        case [1, 2, 3, 4, 5, 6, 7]: return "Every day"
        case [1, 2, 3, 4, 5]: return "Weekdays"
        case [6, 7]: return "Weekends"
        default: return days.map { Self.shortDay($0) }.joined(separator: ", ")
        }
    }

    public static func shortDay(_ day: Int) -> String {
        ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"][min(max(day, 1), 7) - 1]
    }

    public var windowText: String {
        window == 0 ? "Exactly at the time" : "Up to \(window) min early, based on room sound"
    }
}

/// Moving a repeating alarm for one morning only: the alarm skips that morning and a second one rings once at the new time.
public struct JustOnce: Equatable, Sendable {
    /// The repeating alarm, with that morning skipped.
    public let skipped: DeviceAlarm
    /// The one that rings once, at the new time.
    public let extra: DeviceAlarm
    /// When the new time rings.
    public let at: Date
    /// NOCTIS only skips the alarm it rings next. A new time after the usual one can go in one save; an earlier one would be
    /// next itself, so the skip has to reach NOCTIS first.
    public let oneSave: Bool
}

extension DeviceAlarm {
    /// Nil when NOCTIS couldn't keep it: the alarm doesn't repeat, isn't the one it rings next, already has a skip, every slot
    /// is taken, or the new time on that morning is already over.
    public func justOnce(hour: Int, minute: Int, among alarms: [DeviceAlarm], after now: Date,
                         calendar: Calendar = .current) -> JustOnce? {
        guard alarms.count < Self.limit, !isSkipped(after: now, calendar: calendar),
              canSkip(among: alarms, after: now, calendar: calendar),
              let key = nextOccurrenceDateKey(after: now, calendar: calendar) else { return nil }
        var usual = self
        usual.omit = nil
        guard let usualAt = usual.next(after: now, calendar: calendar) else { return nil }
        var extra = DeviceAlarm(hour: hour, minute: minute, days: [], window: window, date: key, zone: zone, tone: tone,
                                melodyTone: melodyTone, volume: volume)
        extra.explicitMelody = melodyTone != nil
        guard let at = extra.oneOffDate(calendar: calendar), at > now else { return nil }
        var skipped = self
        skipped.omit = key
        return JustOnce(skipped: skipped, extra: extra, at: at, oneSave: at > usualAt)
    }

    /// "weekday", "day", "weekend" or "Mon, Wed", to follow the word "every".
    public var everyText: String {
        switch days {
        case [1, 2, 3, 4, 5, 6, 7]: return "day"
        case [1, 2, 3, 4, 5]: return "weekday"
        case [6, 7]: return "weekend"
        default: return days.map { Self.shortDay($0) }.joined(separator: ", ")
        }
    }
}

/// Visual timeline mapping earliest possible wake, planned sunrise, and latest ring on one axis (#12).
public struct AlarmTimeline: Equatable, Sendable {
    public let earliestWake: Date
    public let plannedSunrise: Date?
    public let latestRing: Date
    public let spanStart: Date
    public let crossesMidnight: Bool
    public let earliestFraction: Double
    public let sunriseFraction: Double?
    public let latestFraction: Double

    public static func build(
        ringAt: Date,
        windowMinutes: Int,
        sunriseMinutes: Int?,
        calendar: Calendar = .current
    ) -> AlarmTimeline {
        let clampedWindow = max(0, windowMinutes)
        let clampedSunrise = max(0, sunriseMinutes ?? 0)
        let earliest = ringAt.addingTimeInterval(-Double(clampedWindow) * 60)
        let sunrise = clampedSunrise > 0 ? ringAt.addingTimeInterval(-Double(clampedSunrise) * 60) : nil
        let start = min(earliest, sunrise ?? earliest)
        let total = ringAt.timeIntervalSince(start)
        let earliestPos = total > 0 ? earliest.timeIntervalSince(start) / total : 1.0
        let sunrisePos = sunrise.map { total > 0 ? $0.timeIntervalSince(start) / total : 1.0 }
        let startDay = calendar.startOfDay(for: start)
        let ringDay = calendar.startOfDay(for: ringAt)
        let crosses = startDay != ringDay
        return AlarmTimeline(
            earliestWake: earliest,
            plannedSunrise: sunrise,
            latestRing: ringAt,
            spanStart: start,
            crossesMidnight: crosses,
            earliestFraction: min(max(earliestPos, 0), 1),
            sunriseFraction: sunrisePos.map { min(max($0, 0), 1) },
            latestFraction: 1.0
        )
    }

    public static func build(
        for alarm: DeviceAlarm,
        after now: Date,
        calendar: Calendar = .current
    ) -> AlarmTimeline {
        let resolvedCal = alarm.resolvedCalendar(calendar)
        let ringAt: Date
        if let next = alarm.next(after: now, calendar: resolvedCal) {
            ringAt = next
        } else {
            var preview = alarm
            preview.on = true
            preview.omit = nil
            ringAt = preview.next(after: now, calendar: resolvedCal)
                ?? resolvedCal.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: now)
                ?? now
        }
        return build(
            ringAt: ringAt,
            windowMinutes: alarm.window,
            sunriseMinutes: nil,
            calendar: resolvedCal
        )
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

public enum SmartWake {
    public static func isLightMoment(now: Date, recent epochs: [SleepEpoch]) -> Bool {
        let last = epochs.suffix(2)
        guard let newest = last.last, now.timeIntervalSince(newest.start) < 2 * SleepEpoch.seconds else { return false }
        let stirring = last.reduce(0) { $0 + $1.movements }
        let talking = last.contains { $0.sounds.contains(.talking) }
        return stirring >= 2 || talking
    }

    public static func shouldWake(now: Date, alarm: Date, window: Int, recent epochs: [SleepEpoch]) -> Bool {
        guard window > 0, now < alarm, now >= alarm.addingTimeInterval(-Double(window) * 60) else { return false }
        return isLightMoment(now: now, recent: epochs)
    }
}
