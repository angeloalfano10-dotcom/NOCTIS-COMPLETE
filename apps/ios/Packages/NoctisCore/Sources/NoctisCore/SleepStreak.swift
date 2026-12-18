import Foundation

/// The sleep streak, like a language app's daily streak: every morning NOCTIS wakes you after at least your goal in bed, the
/// streak grows by one. Miss a morning (too short, or no night at all) and it starts again. A morning that hasn't come yet
/// never breaks it, so the streak still stands all day until tonight is tracked.
///
/// A day is the calendar day the night ended on (the wake-up day). When a day has more than one night, the longest counts.
public struct SleepStreak: Equatable, Sendable {
    public enum Mark: String, Equatable, Sendable {
        /// In bed for the goal or longer.
        case hit
        /// A night was tracked, but it was shorter than the goal.
        case short
        /// No night tracked that day.
        case none
        /// Today, before a night has ended: still to play for.
        case today
    }

    public struct Day: Equatable, Sendable, Identifiable {
        public let date: Date
        public let mark: Mark
        /// The longest time in bed that day, if any night was tracked.
        public let inBed: TimeInterval?
        public var id: Date { date }
    }

    /// Nights in a row, up to this morning (or last morning, before tonight is tracked).
    public let current: Int
    /// The longest streak in the kept nights.
    public let best: Int
    /// The last seven days, oldest first, ending today.
    public let week: [Day]
    /// The goal the streak was worked out for.
    public let goal: TimeInterval
    /// True when this morning's night is the one that made `current` (it went up today).
    public let grewToday: Bool

    /// A night a few minutes under the goal still counts: nobody should lose a streak to one snooze.
    public static let grace: TimeInterval = 5 * 60
    public static let goalRange: ClosedRange<TimeInterval> = (5 * 3600)...(11 * 3600)
    public static let defaultGoal: TimeInterval = 7.5 * 3600

    public static func meets(_ inBed: TimeInterval, goal: TimeInterval) -> Bool {
        inBed > 0 && inBed + grace >= goal
    }

    public static func build(nights: [SleepNight], goal: TimeInterval, today: Date, calendar: Calendar = .current) -> SleepStreak {
        let todayKey = calendar.startOfDay(for: today)
        var longest: [Date: TimeInterval] = [:]
        for night in nights where night.inBed > 0 {
            let day = calendar.startOfDay(for: night.end)
            guard day <= todayKey else { continue }
            longest[day] = max(longest[day] ?? 0, night.inBed)
        }
        func mark(_ day: Date) -> Mark {
            if let t = longest[day] { return meets(t, goal: goal) ? .hit : .short }
            return day == todayKey ? .today : .none
        }
        func back(_ day: Date, _ n: Int) -> Date { calendar.date(byAdding: .day, value: -n, to: day) ?? day }

        // Current: count back from today; a today with nothing yet skips to yesterday.
        var cursor = todayKey
        if mark(cursor) == .today { cursor = back(cursor, 1) }
        var current = 0
        while mark(cursor) == .hit {
            current += 1
            cursor = back(cursor, 1)
        }

        // Best: the longest run of hit days anywhere in the kept nights.
        var best = 0
        var run = 0
        var previous: Date?
        for day in longest.keys.sorted() {
            guard mark(day) == .hit else { run = 0; previous = day; continue }
            if let previous, calendar.date(byAdding: .day, value: 1, to: previous) == day, run > 0 {
                run += 1
            } else {
                run = 1
            }
            best = max(best, run)
            previous = day
        }

        let week = (0..<7).reversed().map { n -> Day in
            let day = back(todayKey, n)
            return Day(date: day, mark: mark(day), inBed: longest[day])
        }
        return SleepStreak(current: current, best: max(best, current), week: week, goal: goal,
                           grewToday: mark(todayKey) == .hit)
    }

    /// "7 h 30 min" style for the goal.
    public var goalText: String { sleepDuration(goal) }

    /// One plain sentence for the top of the card.
    public var headline: String {
        switch current {
        case 0: return week.last?.mark == .short ? "Streak reset. Tonight starts a new one." : "Start a streak tonight."
        case 1: return "1 night in a row"
        default: return "\(current) nights in a row"
        }
    }

    /// What keeps the streak going tonight.
    public var nudge: String {
        current == 0 ? "Spend \(goalText) in bed and NOCTIS starts counting."
            : "Spend \(goalText) in bed tonight to make it \(current + 1)."
    }
}
