import Foundation

/// How a morning felt, from the person's own tap after waking. NOCTIS hears the room, not the sleeper, so this is the other
/// half of the story: the tips and patterns weigh both.
public enum MorningFeeling: Int, Codable, Sendable, CaseIterable, Comparable {
    case awful = 1, meh, okay, good, great

    public var title: String {
        switch self {
        case .awful: return "Awful"
        case .meh: return "Meh"
        case .okay: return "Okay"
        case .good: return "Good"
        case .great: return "Great"
        }
    }

    /// What NOCTIS says back.
    public var reply: String {
        switch self {
        case .awful: return "Oof. Sorry. Let’s make tonight kinder."
        case .meh: return "Running on fumes? Easy day, early night."
        case .okay: return "Fair. There’s room for better, and we’ll find it."
        case .good: return "Nice. Whatever you did last night, do it again."
        case .great: return "Look at you. Gold star, sleep champion."
        }
    }

    public static func < (a: MorningFeeling, b: MorningFeeling) -> Bool { a.rawValue < b.rawValue }
}

/// One number about a night next to the person's usual, so "6 h 40 min" means something.
public struct SleepFigure: Equatable, Sendable, Identifiable {
    public enum Kind: String, Sendable { case quiet, settle, stretch, restless, inBed }
    public enum Trend: Equatable, Sendable { case better, worse, same, none }

    public let kind: Kind
    public let title: String
    public let value: String
    /// "18 min more than usual", or nil with fewer than three other nights to compare with.
    public let comparison: String?
    public let trend: Trend
    /// The figure as a number (seconds, or a count), and the usual it is compared with: the plain bars draw these.
    public var amount: Double = 0
    public var usual: Double?
    /// True when more of it is good (more calm, fewer noisy moments is false).
    public var higherIsBetter = true
    public var id: Kind { kind }
}

/// A pattern the nights show, in one plain sentence, with the numbers behind it.
public struct SleepPattern: Equatable, Sendable, Identifiable {
    public let id: String
    public let symbol: String
    public let title: String
    public let detail: String
}

/// Something to try tonight, chosen because the nights point to it.
public struct SleepTip: Equatable, Sendable, Identifiable {
    public let id: String
    public let symbol: String
    public let title: String
    /// Why this one: the person's own numbers.
    public let because: String
    public let howTo: String
}

/// Reads the nights NOCTIS kept and the mornings the person rated, and says what they mean. Every sentence comes from the
/// numbers; when there aren't enough nights it says so instead of guessing. Quiet means the room stayed calm, which is a
/// sign of rest, not a measure of sleep.
public enum SleepCoach {
    /// Adults do best with seven hours or more (CDC); the plan aims a little higher, for the time it takes to settle.
    public static let enough: TimeInterval = 7 * 3600
    /// Nights needed before a pattern is worth saying.
    public static let patternNights = 3

    // MARK: Last night

    /// A headline with some personality, and the line under it.
    public static func verdict(for night: SleepNight, among nights: [SleepNight]) -> (title: String, line: String) {
        guard night.hasObservedData else {
            return ("Not much to go on.", "NOCTIS only caught \(sleepDuration(night.observedDuration)) of readings. Keep it plugged in and close by tonight.")
        }
        let quiet = night.observedQuietTime
        let restless = night.soundPeriodCount
        let title: String
        switch quiet {
        case (7.5 * 3600)...: title = restless <= 6 ? "Now that’s a night." : "Long, if a little lively."
        case enough...: title = restless <= 8 ? "A solid one." : "Plenty of rest, busy room."
        case (6.0 * 3600)...: title = "Not bad, not epic."
        case (5.0 * 3600)...: title = "A bit on the short side."
        default: title = "Rough one, huh?"
        }
        // The line is time in bed, which everyone understands; the title above still weighs how calm the night was.
        var line = "\(sleepDuration(night.inBed)) in bed"
        let others = comparable(excluding: night, among: nights)
        if others.count >= patternNights {
            let usual = others.map(\.inBed).reduce(0, +) / Double(others.count)
            let d = night.inBed - usual
            if abs(d) >= 10 * 60 {
                line += ", \(sleepDuration(abs(d))) \(d > 0 ? "more" : "less") than your usual"
            } else {
                line += ", right on your usual"
            }
        }
        return (title, line + ".")
    }

    /// Last night's figures, each next to the person's usual.
    public static func figures(for night: SleepNight, among nights: [SleepNight]) -> [SleepFigure] {
        let others = comparable(excluding: night, among: nights)
        func mean(_ values: [Double]) -> Double? {
            values.count >= patternNights ? values.reduce(0, +) / Double(values.count) : nil
        }
        func figure(_ kind: SleepFigure.Kind, _ title: String, _ value: Double, usual: Double?, higherIsBetter: Bool,
                    format: (Double) -> String, threshold: Double, unit: (Double) -> String) -> SleepFigure {
            guard let usual else {
                return SleepFigure(kind: kind, title: title, value: format(value), comparison: nil, trend: .none,
                                   amount: value, usual: nil, higherIsBetter: higherIsBetter)
            }
            let d = value - usual
            guard abs(d) >= threshold else {
                return SleepFigure(kind: kind, title: title, value: format(value), comparison: "Same as usual", trend: .same,
                                   amount: value, usual: usual, higherIsBetter: higherIsBetter)
            }
            let better = (d > 0) == higherIsBetter
            return SleepFigure(kind: kind, title: title, value: format(value),
                               comparison: "\(unit(abs(d))) \(d > 0 ? "more" : "less") than usual",
                               trend: better ? .better : .worse, amount: value, usual: usual, higherIsBetter: higherIsBetter)
        }
        var out: [SleepFigure] = [
            figure(.quiet, "Quiet time", night.observedQuietTime, usual: mean(others.map(\.observedQuietTime)),
                   higherIsBetter: true, format: sleepDuration, threshold: 10 * 60, unit: sleepDuration),
        ]
        if let settle = night.latency {
            out.append(figure(.settle, "Settled after", settle, usual: mean(others.compactMap(\.latency)),
                              higherIsBetter: false, format: sleepDuration, threshold: 5 * 60, unit: sleepDuration))
        }
        out.append(figure(.stretch, "Longest calm stretch", night.longestQuietStretch,
                          usual: mean(others.map(\.longestQuietStretch)), higherIsBetter: true,
                          format: sleepDuration, threshold: 10 * 60, unit: sleepDuration))
        out.append(figure(.restless, "Restless moments", Double(night.soundPeriodCount),
                          usual: mean(others.map { Double($0.soundPeriodCount) }), higherIsBetter: false,
                          format: { "\(Int($0))" }, threshold: 2, unit: { "\(Int($0.rounded()))" }))
        out.append(figure(.inBed, "Time in bed", night.inBed, usual: mean(others.map(\.inBed)), higherIsBetter: true,
                          format: sleepDuration, threshold: 10 * 60, unit: sleepDuration))
        return out
    }

    /// The hour of the night with the most restless moments, when one stands out: "3 AM".
    public static func busiestHour(of night: SleepNight, calendar: Calendar = .current) -> Int? {
        var counts: [Int: Int] = [:]
        for run in night.roomRuns where run.state == .disturbed {
            counts[calendar.component(.hour, from: run.start), default: 0] += 1
        }
        guard let top = counts.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value }),
              top.value >= 3, top.value * 3 >= night.soundPeriodCount else { return nil }
        return top.key
    }

    // MARK: Across nights

    /// What the last couple of weeks show. Empty below three good nights.
    public static func patterns(nights: [SleepNight], feelings: [UUID: MorningFeeling] = [:],
                                calendar: Calendar = .current) -> [SleepPattern] {
        let good = recent(nights)
        guard good.count >= patternNights else { return [] }
        var out: [SleepPattern] = []

        // Average quiet against the seven-hour mark.
        let avg = good.map(\.observedQuietTime).reduce(0, +) / Double(good.count)
        let short = good.filter { $0.observedQuietTime < enough }.count
        out.append(SleepPattern(
            id: "average", symbol: "moon.zzz.fill",
            title: "You average \(sleepDuration(avg)) of calm a night",
            detail: short == 0 ? "Every one of your last \(good.count) nights cleared seven hours. Lovely."
                : "\(short) of your last \(good.count) nights came in under seven hours, the least most adults need."))

        // Bedtime swing.
        if let spread = SleepTrend.bedtimeSpread(good, calendar: calendar) {
            let typical = typicalBedtime(good, calendar: calendar)
            let title = spread <= 30 ? "Your bedtime is steady" : "Your bedtime wanders"
            out.append(SleepPattern(
                id: "bedtime", symbol: "bed.double.fill",
                title: title,
                detail: "Usually around \(clock(typical)), give or take \(sleepDuration(spread * 60))."
                    + (spread > 45 ? " A steadier bedtime is the cheapest sleep upgrade there is." : "")))
        }

        // Calmest hours.
        if let (from, to) = calmestHours(good, calendar: calendar) {
            out.append(SleepPattern(
                id: "calm", symbol: "sparkles",
                title: "Your calmest hours: \(hourName(from)) to \(hourName(to))",
                detail: "That’s when the room is quietest across your nights. Protect it: no late notifications, no early light."))
        }

        // Settling.
        let settles = good.compactMap(\.latency)
        if settles.count >= patternNights {
            let s = settles.reduce(0, +) / Double(settles.count)
            out.append(SleepPattern(
                id: "settle", symbol: "wind",
                title: "It takes you about \(sleepDuration(s)) to settle",
                detail: s <= 20 * 60 ? "Right in the healthy range. Your wind-down works."
                    : "A bit longer than the usual 10 to 20 minutes. A calmer last hour can bring it down."))
        }

        // Feelings against quiet time.
        let rated = good.compactMap { n in feelings[n.id].map { (n, $0) } }
        if rated.count >= patternNights {
            let goodMornings = rated.filter { $0.1 >= .good }.map { $0.0.observedQuietTime }
            let roughMornings = rated.filter { $0.1 <= .meh }.map { $0.0.observedQuietTime }
            if !goodMornings.isEmpty, !roughMornings.isEmpty {
                let g = goodMornings.reduce(0, +) / Double(goodMornings.count)
                let r = roughMornings.reduce(0, +) / Double(roughMornings.count)
                if g - r >= 20 * 60 {
                    out.append(SleepPattern(
                        id: "feel", symbol: "face.smiling",
                        title: "You feel best after \(sleepDuration((g / 900).rounded() * 900))",
                        detail: "Your good mornings followed \(sleepDuration(g - r)) more quiet than your rough ones. Your own numbers, not a textbook."))
                }
            }
        }
        return out
    }

    // MARK: Tonight

    /// The bedtime that leaves enough quiet before the alarm, counting the person's usual time to settle.
    public static func bedtime(before alarm: Date, nights: [SleepNight], goal: TimeInterval = enough + 30 * 60) -> Date {
        let settles = recent(nights).compactMap(\.latency)
        let settle = settles.isEmpty ? 15 * 60 : min(45 * 60, settles.reduce(0, +) / Double(settles.count))
        let plan = alarm.addingTimeInterval(-goal - settle)
        // To the nearest five minutes, earlier.
        let t = plan.timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (t / 300).rounded(.down) * 300)
    }

    /// Up to three things to try, the most useful first, each with the numbers that chose it.
    public static func tips(nights: [SleepNight], feelings: [UUID: MorningFeeling] = [:], nextAlarm: Date?,
                            now: Date, goal: TimeInterval = enough + 30 * 60, calendar: Calendar = .current,
                            limit: Int = 3) -> [SleepTip] {
        let good = recent(nights)
        var out: [SleepTip] = []

        if let alarm = nextAlarm, alarm > now {
            let bed = bedtime(before: alarm, nights: nights, goal: goal)
            if bed > now {
                out.append(SleepTip(
                    id: "bedtime", symbol: "bed.double.fill",
                    title: "In bed by \(clock(bed))",
                    because: "Your alarm is at \(clock(alarm)). That gives you your \(sleepDuration(goal)) goal, plus your usual time to settle.",
                    howTo: "Start winding down 30 minutes before. NOCTIS dims its face when you tap Start sleep."))
            }
        }

        if good.count >= patternNights {
            let avg = good.map(\.observedQuietTime).reduce(0, +) / Double(good.count)
            if let spread = SleepTrend.bedtimeSpread(good, calendar: calendar), spread > 45 {
                out.append(SleepTip(
                    id: "steady", symbol: "metronome.fill",
                    title: "Pick one bedtime and keep it",
                    because: "Your bedtimes swing by about \(sleepDuration(spread * 60)) from night to night.",
                    howTo: "Same time every night, weekends too, within half an hour. Your body clock loves boring."))
            }
            let settles = good.compactMap(\.latency)
            if settles.count >= patternNights, settles.reduce(0, +) / Double(settles.count) > 20 * 60 {
                out.append(SleepTip(
                    id: "settle", symbol: "iphone.slash",
                    title: "Screens down 30 minutes before bed",
                    because: "You take about \(sleepDuration(settles.reduce(0, +) / Double(settles.count))) to settle. Ten to twenty is typical.",
                    howTo: "Read, stretch, or just lie there and listen to the rain. Still awake after 20 minutes? Get up and do something calm until you’re sleepy."))
            }
            let restless = Double(good.map(\.soundPeriodCount).reduce(0, +)) / Double(good.count)
            if restless >= 8 {
                out.append(SleepTip(
                    id: "room", symbol: "ear.fill",
                    title: "Make the room quieter",
                    because: "NOCTIS heard about \(Int(restless.rounded())) restless moments a night.",
                    howTo: "Close the window, move noisy chargers out, try earplugs or a fan for steady sound. Cool, dark and quiet wins."))
            }
            if avg < enough {
                out.append(SleepTip(
                    id: "more", symbol: "plus.circle.fill",
                    title: "Claw back \(sleepDuration(enough - avg))",
                    because: "You average \(sleepDuration(avg)) of quiet. Seven hours is the floor for most adults.",
                    howTo: "Go to bed 15 minutes earlier each night this week, not all at once."))
            }
            let rated = good.compactMap { feelings[$0.id] }
            if rated.count >= patternNights, rated.filter({ $0 <= .meh }).count * 2 > rated.count, avg >= enough {
                out.append(SleepTip(
                    id: "quality", symbol: "cup.and.saucer.fill",
                    title: "Coffee before 2 PM only",
                    because: "The room was calm and the hours were there, but you still woke up meh most mornings.",
                    howTo: "Caffeine lingers for hours. Cut it after lunch and go easy on late drinks and big dinners."))
            }
        }
        // Always good: morning light sets the body clock.
        out.append(SleepTip(
            id: "light", symbol: "sun.max.fill",
            title: "Get outside within an hour of waking",
            because: "Morning daylight is what tells your body clock when the day starts.",
            howTo: "Ten minutes outside, even when it’s cloudy. Tonight’s sleepiness starts this morning."))
        return Array(out.prefix(limit))
    }

    // MARK: Pieces

    /// The nights that can be compared: enough readings, most recent first, at most 14.
    static func recent(_ nights: [SleepNight]) -> [SleepNight] {
        Array(nights.filter(\.isValidForReview).sorted { $0.end > $1.end }.prefix(14))
    }

    static func comparable(excluding night: SleepNight, among nights: [SleepNight]) -> [SleepNight] {
        recent(nights.filter { $0.id != night.id })
    }

    /// Minutes after noon, so 23:30 and 00:30 average to midnight.
    static func typicalBedtime(_ nights: [SleepNight], calendar: Calendar) -> DateComponents {
        let minutes = nights.map { n -> Double in
            let c = calendar.dateComponents([.hour, .minute], from: n.start)
            var m = Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
            if m < 12 * 60 { m += 24 * 60 }
            return m
        }
        let mean = Int((minutes.reduce(0, +) / Double(max(1, minutes.count))).rounded()) % (24 * 60)
        return DateComponents(hour: mean / 60, minute: mean % 60)
    }

    /// The three-hour window with the highest share of quiet readings, when it beats the night as a whole.
    static func calmestHours(_ nights: [SleepNight], calendar: Calendar) -> (Int, Int)? {
        var quiet = [Double](repeating: 0, count: 24), seen = [Double](repeating: 0, count: 24)
        for n in nights {
            for (i, state) in n.slotStates.enumerated() where state != .missing {
                let h = calendar.component(.hour, from: n.start.addingTimeInterval(Double(i) * SleepEpoch.seconds))
                seen[h] += 1
                if state == .quiet { quiet[h] += 1 }
            }
        }
        var best: (start: Int, share: Double)?
        for h in 0..<24 {
            let hours = (0..<3).map { (h + $0) % 24 }
            let s = hours.map { seen[$0] }.reduce(0, +)
            // Each hour must be in most nights, so a lone late night doesn't count.
            guard hours.allSatisfy({ seen[$0] >= Double(nights.count) * 60 }) else { continue }
            let share = hours.map { quiet[$0] }.reduce(0, +) / s
            if share > (best?.share ?? 0) { best = (h, share) }
        }
        let total = seen.reduce(0, +)
        guard let best, total > 0, best.share > quiet.reduce(0, +) / total + 0.03 else { return nil }
        return (best.start, (best.start + 3) % 24)
    }

    static func hourName(_ h: Int) -> String {
        switch h {
        case 0: return "midnight"
        case 12: return "noon"
        case 1..<12: return "\(h) AM"
        default: return "\(h - 12) PM"
        }
    }

    /// How times read in these sentences. The app sets it to the phone's own style (12 or 24 hour).
    nonisolated(unsafe) public static var timeText: (Date) -> String = { date in
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let h = c.hour ?? 0, m = c.minute ?? 0
        return "\(h % 12 == 0 ? 12 : h % 12):\(m < 10 ? "0" : "")\(m) \(h < 12 ? "AM" : "PM")"
    }

    static func clock(_ c: DateComponents, calendar: Calendar = .current) -> String {
        let day = calendar.startOfDay(for: Date())
        return clock(calendar.date(bySettingHour: c.hour ?? 0, minute: c.minute ?? 0, second: 0, of: day) ?? day)
    }

    static func clock(_ date: Date, calendar: Calendar = .current) -> String { timeText(date) }
}
