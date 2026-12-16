import Foundation

/// Words and times the screens share.
public enum Words {
    private static func hourMinute(_ date: Date, _ calendar: Calendar) -> (hour: Int, minute: Int) {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return (c.hour ?? 0, c.minute ?? 0)
    }

    /// "Just now", "2 min ago" under an hour; after that the clock time, with the day if it isn't today.
    public static func ago(_ date: Date, now: Date = Date(), calendar: Calendar = .current) -> String {
        let seconds = now.timeIntervalSince(date)
        if seconds < 60 { return "just now" }
        if seconds < 3600 { return "\(Int(seconds / 60)) min ago" }
        if calendar.isDate(date, inSameDayAs: now) { return "at " + date.formatted(date: .omitted, time: .shortened) }
        return date.formatted(date: .abbreviated, time: .shortened)
    }

    /// "Good evening", for the greeting above the owner's name.
    public static func greeting(at date: Date = Date(), calendar: Calendar = .current) -> String {
        switch hourMinute(date, calendar).hour {
        case 5...11: return "Good morning"
        case 12...17: return "Good afternoon"
        case 18...21: return "Good evening"
        default: return "Good night"
        }
    }

    /// "It’s 21:14. Good evening.", like the site's hero line.
    public static func nowLine(at date: Date = Date(), calendar: Calendar = .current) -> String {
        let (h, m) = hourMinute(date, calendar)
        let part: String
        switch h {
        case 5...11: part = "Good morning."
        case 12...17: part = "Good afternoon."
        case 18...21: part = "Good evening."
        default: part = "Time to wind down."
        }
        return "It’s " + String(format: "%02d:%02d", h, m) + ". " + part
    }

    /// "2026-12-13", the day after `date` in this calendar: how calendar events say which day they are on.
    public static func tomorrowKey(from date: Date = Date(), calendar: Calendar = .current) -> String {
        let next = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        let c = calendar.dateComponents([.year, .month, .day], from: next)
        return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
    }

    /// The first thing tomorrow: a timed event before an all-day one.
    public static func firstEvent(on day: String, in events: [CalendarEvent]) -> CalendarEvent? {
        events.first { $0.date == day && !$0.allDay } ?? events.first { $0.date == day }
    }

    /// "Today", "Tomorrow", or "Mon 14 Dec", for an event's date (as "YYYY-MM-DD").
    public static func dayLabel(_ key: String, now: Date = Date(), calendar: Calendar = .current) -> String {
        let today = tomorrowKey(from: calendar.date(byAdding: .day, value: -1, to: now) ?? now, calendar: calendar)
        if key == today { return "Today" }
        if key == tomorrowKey(from: now, calendar: calendar) { return "Tomorrow" }
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return key }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        guard let date = calendar.date(from: c) else { return key }
        let f = DateFormatter()
        f.calendar = calendar
        f.locale = Locale(identifier: "en_GB")
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE d MMM"
        return f.string(from: date)
    }

    /// "17°" style temperatures.
    public static func degrees(_ n: Int) -> String { "\(n)°" }

    /// The line under the forecast: "High 18°, low 11°, 40% chance of rain".
    public static func weatherDetail(_ m: Morning) -> String {
        "High \(degrees(m.high)), low \(degrees(m.low))" + (m.rainChance >= 20 ? ", \(m.rainChance)% chance of rain" : "")
    }
}

/// Things to say to NOCTIS, shown on Tonight and in the Assistant tab.
public enum TrySaying {
    public static let all = [
        "Add dinner with Sam on Saturday at eight.",
        "Move my dentist to Friday at ten.",
        "Tell Maya I’m running ten minutes late.",
        "Wake me at 6:30 on weekdays.",
        "What’s first tomorrow?",
        "Talk to me more calmly.",
    ]
}
