import Foundation

/// When the person goes to bed and gets up, night by night: the part of sleep they decide. The Sleep page draws it as a
/// chart and builds its advice on it: a steadier bedtime, an alarm that fits the goal.
public struct SleepSchedule: Equatable, Sendable {
    public struct Night: Identifiable, Equatable, Sendable {
        public let id: UUID
        public let start: Date
        public let end: Date
        /// Minutes after noon of the evening it began: 23:30 is 690, 07:00 the next day is 1140.
        public let bed: Double
        public let up: Double
        public let inBed: TimeInterval
    }

    /// The last seven nights with a time in bed, oldest first.
    public let nights: [Night]
    /// The usual bedtime and wake time, from three nights or more.
    public let usualBed: DateComponents?
    public let usualUp: DateComponents?
    /// How far bedtimes and wake times swing from night to night, in minutes (one standard deviation).
    public let bedSpread: Double?
    public let upSpread: Double?

    public static func build(nights all: [SleepNight], calendar: Calendar = .current) -> SleepSchedule {
        let recent = all.filter { $0.inBed > 30 * 60 }.sorted { $0.start > $1.start }.prefix(7)
        let rows = recent.reversed().map { n in
            Night(id: n.id, start: n.start, end: n.end, bed: afterNoon(n.start, calendar: calendar),
                  up: afterNoon(n.start, calendar: calendar) + n.end.timeIntervalSince(n.start) / 60, inBed: n.inBed)
        }
        guard rows.count >= 3 else {
            return SleepSchedule(nights: rows, usualBed: nil, usualUp: nil, bedSpread: nil, upSpread: nil)
        }
        func mean(_ xs: [Double]) -> Double { xs.reduce(0, +) / Double(xs.count) }
        func spread(_ xs: [Double]) -> Double {
            let m = mean(xs)
            return (xs.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(xs.count)).squareRoot()
        }
        let beds = rows.map(\.bed), ups = rows.map(\.up)
        return SleepSchedule(nights: rows, usualBed: clock(mean(beds)), usualUp: clock(mean(ups)),
                             bedSpread: spread(beds), upSpread: spread(ups))
    }

    /// Minutes after noon on the day the evening belongs to (a night that starts at 1 AM counts as late in the evening).
    static func afterNoon(_ date: Date, calendar: Calendar) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        var m = Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) - 12 * 60
        if m < 0 { m += 24 * 60 }
        return m
    }

    static func clock(_ afterNoon: Double) -> DateComponents {
        let m = (Int(afterNoon.rounded()) + 12 * 60) % (24 * 60)
        return DateComponents(hour: m / 60, minute: m % 60)
    }

    /// How steady the schedule is, in plain words, or nil before there are three nights.
    public var steadiness: String? {
        guard let bedSpread, let upSpread else { return nil }
        let worst = max(bedSpread, upSpread)
        if worst <= 30 { return "Steady. Your body clock likes that." }
        if worst <= 60 { return "Fairly steady. Within half an hour every night would be even better." }
        return "All over the place. A fixed wake time, weekends too, is the quickest fix."
    }
}

/// A wake time that fits a bedtime: the one that gives the goal, and nearby ones that end a sleep cycle (about every
/// 90 minutes), when waking tends to feel lighter.
public struct AlarmIdea: Identifiable, Equatable, Sendable {
    public let id: String
    public let hour: Int
    public let minute: Int
    public let title: String
    public let detail: String
    public let best: Bool

    public static let cycle: TimeInterval = 90 * 60

    /// Ideas for going to bed at `bedtime`: the goal first, then the cycle ends within two hours of it.
    public static func ideas(bedtime: Date, settle: TimeInterval, goal: TimeInterval,
                             calendar: Calendar = .current, timeText: (Date) -> String) -> [AlarmIdea] {
        func round5(_ d: Date) -> Date {
            let t = d.timeIntervalSinceReferenceDate
            return Date(timeIntervalSinceReferenceDate: (t / 300).rounded() * 300)
        }
        func idea(_ id: String, _ at: Date, _ detail: String, best: Bool) -> AlarmIdea {
            let c = calendar.dateComponents([.hour, .minute], from: at)
            return AlarmIdea(id: id, hour: c.hour ?? 7, minute: c.minute ?? 0, title: timeText(at), detail: detail, best: best)
        }
        let goalAt = round5(bedtime.addingTimeInterval(goal))
        var out = [idea("goal", goalAt, "Your \(sleepDuration(goal)) goal in bed", best: true)]
        let asleep = bedtime.addingTimeInterval(settle)
        for n in 4...7 {
            let at = round5(asleep.addingTimeInterval(Double(n) * cycle))
            guard abs(at.timeIntervalSince(goalAt)) >= 20 * 60, abs(at.timeIntervalSince(goalAt)) <= 120 * 60 else { continue }
            out.append(idea("cycle\(n)", at, "\(n) full sleep cycles, \(sleepDuration(at.timeIntervalSince(bedtime))) in bed", best: false))
        }
        return Array(out.prefix(3))
    }
}
