import Foundation

/// A night with its estimated stages, ready to show.
public struct ReadNight: Equatable, Sendable, Identifiable {
    public let night: SleepNight
    public let slots: [SleepStages.Slot?]
    public let estimate: SleepStages.Estimate

    public var id: UUID { night.id }

    public init(_ night: SleepNight, cycle: Int = 90) {
        self.night = night
        slots = night.stageSlots
        estimate = SleepStages.estimate(slots, cycle: cycle)
    }

    /// The time of a slot.
    public func time(of slot: Int) -> Date { night.start.addingTimeInterval(Double(slot) * SleepEpoch.seconds) }

    /// The loudest slot after falling asleep and before getting up, nil when nothing stood out.
    public var loudest: Int? {
        let from = Int((estimate.latency ?? 0) * 2) + 20, to = slots.count - 20
        guard from < to else { return nil }
        var best: (slot: Int, loud: Double)?
        for i in from..<to {
            guard let s = slots[i] else { continue }
            let loud = s.level + Double(s.bursts) * 3
            if loud > (best?.loud ?? 14) { best = (i, loud) }
        }
        return best?.slot
    }
}

/// What a night was like, in words anyone would use, always against this person's own usual.
public struct NightReading: Equatable, Sendable {
    public enum Mark: Equatable, Sendable { case good, low, usual }

    public struct Row: Equatable, Sendable, Identifiable {
        public var title: String
        public var value: String
        /// "Longer", "About usual". Nil until there are enough nights to know what is usual.
        public var verdict: String?
        public var mark: Mark
        public var id: String { title }
    }

    public var headline: String
    public var summary: String
    public var rows: [Row]
}

/// A day on the week chart, with the night that ended that morning if there was one.
public struct SleepDay: Equatable, Sendable, Identifiable {
    public var day: Date
    public var night: ReadNight?
    public var id: Date { day }
}

/// Something to try tonight. Each comes from the person's own nights, says why, and does the work when tapped.
public struct SleepTip: Equatable, Sendable, Identifiable {
    public enum Action: Equatable, Sendable {
        /// Remind them this many minutes after midnight that it is nearly bedtime.
        case remind(bedtime: Int)
        /// An alarm at this many minutes after midnight.
        case alarm(minutes: Int)
        /// Show this slot of the night.
        case show(slot: Int)
    }

    public var id: String
    public var title: String
    public var why: String
    public var action: Action?
}

/// Everything the Sleep page knows, worked out once from the nights on the phone.
public struct SleepInsights: Equatable, Sendable {
    /// Oldest first, only nights with something recorded.
    public var nights: [ReadNight]
    /// This person's own cycle length and usual time to fall asleep, in minutes.
    public var cycle: Int
    public var latency: Double

    public static let empty = SleepInsights(nights: [], cycle: 90, latency: 15)

    init(nights: [ReadNight], cycle: Int, latency: Double) {
        self.nights = nights
        self.cycle = cycle
        self.latency = latency
    }

    /// Nights "your usual" is worked out from.
    static let recent = 28

    /// Every night the phone keeps. Some work: call it away from the main thread.
    public static func build(_ all: [SleepNight], limit: Int = 90) -> SleepInsights {
        let recent = all.filter(\.hasObservedData).sorted { $0.start < $1.start }.suffix(limit)
        let read = recent.map { ReadNight($0) }
        let late = read.suffix(7).compactMap(\.estimate.timeToSleep)
        let latency = late.isEmpty ? 15 : min(45, max(5, late.reduce(0, +) / Double(late.count)))
        return SleepInsights(nights: read, cycle: SleepStages.learn(read.map(\.estimate)), latency: latency)
    }

    public var last: ReadNight? { nights.last }

    private func readable(except id: UUID? = nil) -> [ReadNight] {
        nights.suffix(Self.recent).filter { $0.estimate.isReadable && $0.estimate.isWhole && $0.id != id }
    }

    /// How many more whole nights are needed before this one can be held against the person's usual. 0 when it already is.
    public func nightsUntilUsual(_ night: ReadNight) -> Int {
        guard night.estimate.isReadable, night.estimate.isWhole else { return 0 }
        return max(0, 3 - readable(except: night.id).count)
    }

    private static func mean(_ nights: [ReadNight], _ value: (ReadNight) -> Double) -> Double {
        nights.isEmpty ? 0 : nights.reduce(0) { $0 + value($1) } / Double(nights.count)
    }

    /// Usual minutes of a stage, nil until three nights are known.
    public func usual(_ stage: SleepStage) -> Double? {
        let known = readable()
        return known.count < 3 ? nil : Self.mean(known) { $0.estimate.minutes(stage) }
    }

    static func span(_ minutes: Double) -> String { sleepDuration(minutes.rounded() * 60) }

    static func times(_ count: Int) -> String {
        switch count {
        case 0: return "Not once"
        case 1: return "Once"
        case 2: return "Twice"
        default: return "\(count) times"
        }
    }

    /// Lying still straight after Start sleep reads as no time at all, which nobody would believe.
    static func latencySpan(_ minutes: Double) -> String { minutes < 5 ? "Under 5 min" : span(minutes) }

    // MARK: One night

    public func reading(of night: ReadNight) -> NightReading {
        let e = night.estimate
        guard e.isReadable else {
            return NightReading(headline: "Not enough to read",
                                summary: "NOCTIS couldn’t tell when you were asleep. " + e.reason, rows: [])
        }
        guard e.isWhole else { return part(of: night) }
        let known = readable(except: night.id), knows = known.count >= 3
        let woke = e.wakes, deep = e.minutes(.deep)
        func off(_ value: Double, _ usual: Double, by room: Double) -> Int {
            guard knows else { return 0 }
            return value - usual > room ? 1 : value - usual < -room ? -1 : 0
        }
        let usualSleep = Self.mean(known) { $0.estimate.asleep }
        let more = e.asleep - usualSleep
        let slept = off(e.asleep, usualSleep, by: 20)
        let deeper = off(deep, Self.mean(known) { $0.estimate.minutes(.deep) }, by: 12)
        let restless = off(Double(woke), Self.mean(known) { Double($0.estimate.wakes) }, by: 1.2)
        let latency = e.timeToSleep
        let slower = latency.map { off($0, Self.mean(known.filter { $0.estimate.timeToSleep != nil }) { $0.estimate.timeToSleep ?? 0 }, by: 8) }

        let headline: String
        if !knows { headline = "Your night" }
        else if slept < 0 { headline = "A short night" }
        else if restless > 0 { headline = "A restless night" }
        else if deeper > 0 { headline = "More deep sleep than usual" }
        else if slept > 0 { headline = "A long night" }
        else if deeper < 0 { headline = "Less deep sleep than usual" }
        else { headline = "A good, normal night" }

        let wakes = woke == 0 ? "didn’t wake up" : "woke up \(Self.times(woke).lowercased())"
        let summary: String
        if knows {
            let length = slept == 0 ? "about as long as usual" : "\(Self.span(abs(more))) \(more > 0 ? "longer" : "less") than usual"
            let rest = deeper > 0 ? "more deep sleep than you usually do" : deeper < 0 ? "less deep sleep than you usually do"
                : "your usual deep sleep"
            summary = "By our estimate, you slept \(length), \(wakes) and got \(rest)."
        } else {
            summary = "By our estimate, you slept \(Self.span(e.asleep)), \(wakes) and got \(Self.span(deep)) of deep sleep."
        }

        func row(_ title: String, _ value: String, _ way: Int, up: String, down: String, upIsGood: Bool) -> NightReading.Row {
            NightReading.Row(title: title, value: value,
                             verdict: knows ? (way > 0 ? "\(up) than usual" : way < 0 ? "\(down) than usual" : "About usual") : nil,
                             mark: way == 0 ? .usual : (way > 0) == upIsGood ? .good : .low)
        }
        var rows = [row("Time asleep", Self.span(e.asleep), slept, up: "Longer", down: "Shorter", upIsGood: true)]
        if let latency, let slower {
            rows.append(row("Time to fall asleep", Self.latencySpan(latency), slower, up: "Slower", down: "Faster", upIsGood: false))
        }
        rows.append(row("Woke up", Self.times(woke), restless, up: "More", down: "Fewer", upIsGood: false))
        rows.append(row("Deep sleep", Self.span(deep), deeper, up: "More", down: "Less", upIsGood: true))
        return NightReading(headline: headline, summary: summary, rows: rows)
    }

    /// NOCTIS missed too much of this night to judge it: what it heard is told as that, and compared with nothing.
    private func part(of night: ReadNight) -> NightReading {
        let e = night.estimate, heard = Double(night.slots.lazy.filter { $0 != nil }.count) / 2
        func row(_ title: String, _ value: String) -> NightReading.Row { .init(title: title, value: value, verdict: nil, mark: .usual) }
        var rows = [row("Time asleep", Self.span(e.asleep))]
        if let latency = e.timeToSleep { rows.append(row("Time to fall asleep", Self.latencySpan(latency))) }
        rows += [row("Woke up", Self.times(e.wakes)), row("Deep sleep", Self.span(e.minutes(.deep)))]
        return NightReading(headline: "Part of a night",
                            summary: "NOCTIS recorded \(Self.span(heard)) of your \(Self.span(night.night.inBed / 60)) in bed. By our estimate, you slept \(Self.span(e.asleep)) of that. The rest is unknown.",
                            rows: rows)
    }

    // MARK: The week

    /// The seven days up to `day`, oldest first. A day without a night stays empty; of two nights on one day the longer counts.
    public func week(endingOn day: Date, calendar: Calendar = .current) -> [SleepDay] {
        let end = calendar.startOfDay(for: day)
        return (0..<7).reversed().map { back in
            let d = calendar.date(byAdding: .day, value: -back, to: end) ?? end
            let ended = nights.filter { calendar.isDate($0.night.wakeDay(calendar: calendar), inSameDayAs: d) }
            return SleepDay(day: d, night: ended.max { $0.night.inBed < $1.night.inBed })
        }
    }

    /// One or two sentences on the seven days up to `day`, nil with nothing to say.
    public func weekWords(endingOn day: Date, calendar: Calendar = .current) -> String? {
        func whole(_ end: Date) -> [ReadNight] {
            week(endingOn: end, calendar: calendar).compactMap(\.night).filter { $0.estimate.isReadable && $0.estimate.isWhole }
        }
        let these = whole(day)
        guard !these.isEmpty else { return nil }
        let slept = "By our estimate, you slept \(Self.span(Self.mean(these) { $0.estimate.asleep })) a night on average."
        let before = whole(calendar.date(byAdding: .day, value: -7, to: day) ?? day)
        guard these.count >= 5, before.count >= 5 else { return slept }
        let d = (Self.mean(these) { $0.estimate.minutes(.deep) } - Self.mean(before) { $0.estimate.minutes(.deep) }).rounded()
        if abs(d) < 4 { return slept + " Deep sleep was about the same as the week before." }
        return slept + " Deep sleep was \(Int(abs(d))) min \(d > 0 ? "more" : "less") a night than the week before."
    }

    // MARK: What to try tonight

    /// When they usually go to bed, in minutes after midnight (an hour past midnight is 1500), nil with too few nights.
    public func usualBedtime(calendar: Calendar = .current) -> Int? {
        let beds = nights.suffix(14).map { Self.evening($0.night.start, calendar) }.sorted()
        return beds.count < 3 ? nil : beds[beds.count / 2]
    }

    private static func evening(_ date: Date, _ calendar: Calendar) -> Int {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        let m = (c.hour ?? 0) * 60 + (c.minute ?? 0)
        return m < 12 * 60 ? m + 1440 : m
    }

    static func nearestFive(_ minutes: Double) -> Int { Int((minutes / 5).rounded()) * 5 }

    /// The latest wake time that falls between two cycles, at most 75 minutes before `latest`. Minutes after midnight.
    public func easierWake(before latest: Int, calendar: Calendar = .current) -> Int? {
        guard let bed = usualBedtime(calendar: calendar) else { return nil }
        for k in stride(from: 8, to: 2, by: -1) {
            let end = Self.nearestFive(Double(bed) + latency + Double(k * cycle)) - 1440
            if end <= latest, end >= latest - 75 { return end }
        }
        return nil
    }

    /// Wake times that fall between two cycles for tonight's usual bedtime, with the sleep each gives. Minutes after midnight.
    public func easyWakes(calendar: Calendar = .current) -> [(minutes: Int, sleep: Double)] {
        guard let bed = usualBedtime(calendar: calendar) else { return [] }
        return [4, 5, 6].map { k in
            (((Self.nearestFive(Double(bed) + latency + Double(k * cycle))) + 1440) % 1440, Double(k * cycle))
        }
    }

    /// - Parameters:
    ///   - alarm: the next alarm, in minutes after midnight.
    ///   - clock: writes minutes after midnight the way the phone writes times.
    public func tips(alarm: Int?, calendar: Calendar = .current, clock: (Int) -> String) -> [SleepTip] {
        guard let last, last.estimate.isReadable else { return [] }
        var out: [SleepTip] = []
        let known = readable()
        if known.count >= 6, let bed = usualBedtime(calendar: calendar) {
            // The earlier half of their own nights against the later half.
            let early = known.filter { Self.evening($0.night.start, calendar) < bed }
            let late = known.filter { Self.evening($0.night.start, calendar) >= bed }
            let more = Self.mean(early) { $0.estimate.asleep } - Self.mean(late) { $0.estimate.asleep }
            if early.count >= 3, late.count >= 3, more > 10 {
                let target = Self.nearestFive(Double(bed)) - 15
                out.append(SleepTip(id: "bed", title: "Be in bed by \(clock(target % 1440))",
                                    why: "You sleep about \(Self.span(more)) longer on your earlier nights.",
                                    action: .remind(bedtime: target % 1440)))
            }
        }
        // Never beside "be in bed earlier, you sleep longer": one asks for more sleep, the other takes some away.
        if out.isEmpty, let alarm, let easier = easierWake(before: alarm, calendar: calendar), abs(easier - alarm) >= 5 {
            out.append(SleepTip(id: "wake", title: "Wake up at \(clock(easier))",
                                why: "By our estimate, this falls between two sleep cycles. It is \(Self.span(Double(alarm - easier))) less in bed than with your alarm now.",
                                action: .alarm(minutes: easier)))
        }
        if let loud = last.loudest {
            let c = calendar.dateComponents([.hour, .minute], from: last.time(of: loud))
            out.append(SleepTip(id: "quiet", title: "Make the room quieter",
                                why: "It was loudest at \(clock((c.hour ?? 0) * 60 + (c.minute ?? 0))). If that was a phone or a window, silence it or close it tonight.",
                                action: .show(slot: loud)))
        } else if known.count >= 3, last.estimate.isWhole, let slow = last.estimate.timeToSleep, slow > latency + 8 {
            out.append(SleepTip(id: "wind", title: "Wind down a little earlier",
                                why: "It took you about \(Self.span(slow)) to fall asleep, longer than usual. Try putting your phone away sooner.",
                                action: nil))
        }
        return out
    }
}
