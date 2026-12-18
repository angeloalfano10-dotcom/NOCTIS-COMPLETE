import Foundation

/// Tips the person said they would try, and what happened on those nights. "I'll try it tonight" marks the next night;
/// after a few nights the page can say, from their own numbers, whether it helped. Nothing here is a guess: with too few
/// nights it says so.
public enum SleepTrials {
    /// Nights tried before a result is shown, and other nights to compare them with.
    public static let triedNeeded = 1
    public static let othersNeeded = 3

    /// The night a promise made at `at` belongs to: the first one that starts after it (or up to an hour before, when
    /// the person tapped it in bed) and within 20 hours.
    public static func night(for at: Date, in nights: [SleepNight]) -> SleepNight? {
        nights.filter { $0.start >= at.addingTimeInterval(-3600) && $0.start <= at.addingTimeInterval(20 * 3600) }
            .min { $0.start < $1.start }
    }

    /// True when a promise for `tip` is still waiting for its night.
    public static func pending(_ tip: String, promises: [String: [Date]], nights: [SleepNight], now: Date) -> Bool {
        guard let last = promises[tip]?.max(), now.timeIntervalSince(last) < 20 * 3600 else { return false }
        return night(for: last, in: nights) == nil
    }

    /// What a tip should change, and so what is measured for it.
    public enum Measure: Sendable, Equatable {
        case inBed, settle, restless, feeling

        static func of(_ tip: String) -> Measure {
            switch tip {
            case "bedtime", "steady", "more": return .inBed
            case "settle": return .settle
            case "room": return .restless
            default: return .feeling
            }
        }

        var lowerIsBetter: Bool { self == .settle || self == .restless }
    }

    public struct Result: Identifiable, Equatable, Sendable {
        public enum Verdict: Equatable, Sendable { case helped, same, worse, tooSoon }
        public let id: String
        public let title: String
        public let symbol: String
        public let tried: Int
        public let verdict: Verdict
        /// The sentence, with its numbers.
        public let line: String
        public let measure: Measure
        /// The average on the tried nights and on the others, for the little bars.
        public let triedValue: Double?
        public let otherValue: Double?
    }

    /// One result per tip that was ever tried, the newest first.
    public static func results(promises: [String: [Date]], tips: [String: (title: String, symbol: String)],
                               nights: [SleepNight], feelings: [UUID: MorningFeeling]) -> [Result] {
        let good = nights.filter(\.isValidForReview)
        let ordered = promises.sorted { ($0.value.max() ?? .distantPast) > ($1.value.max() ?? .distantPast) }
        return ordered.compactMap { tip, dates in
            let info = tips[tip] ?? (title(tip), symbol(tip))
            let tried = Set(dates.compactMap { night(for: $0, in: good)?.id })
            let triedNights = good.filter { tried.contains($0.id) }
            let others = good.filter { !tried.contains($0.id) }
            let measure = Measure.of(tip)
            let a = value(measure, triedNights, feelings), b = value(measure, others, feelings)
            guard triedNights.count >= triedNeeded, others.count >= othersNeeded, let a, let b else {
                let n = triedNights.count
                let line = n == 0 ? "Waiting for the first night you try it."
                    : "Tried \(n == 1 ? "once" : "\(n) times"). A few more nights to compare with and NOCTIS can tell if it works."
                return Result(id: tip, title: info.title, symbol: info.symbol, tried: n, verdict: .tooSoon, line: line,
                              measure: measure, triedValue: a, otherValue: b)
            }
            let change = b == 0 ? 0 : (a - b) / b
            let better = measure.lowerIsBetter ? change < -0.1 : change > (measure == .inBed ? 0.04 : 0.1)
            let worse = measure.lowerIsBetter ? change > 0.1 : change < (measure == .inBed ? -0.04 : -0.1)
            let verdict: Result.Verdict = better ? .helped : worse ? .worse : .same
            let nightsText = triedNights.count == 1 ? "the night you tried it" : "the \(triedNights.count) nights you tried it"
            let what: String
            switch measure {
            case .inBed: what = "On \(nightsText) you were in bed \(sleepDuration(a)), against \(sleepDuration(b)) on other nights."
            case .settle: what = "On \(nightsText) you settled in \(sleepDuration(a)), against \(sleepDuration(b)) on other nights."
            case .restless: what = "On \(nightsText) the room got noisy \(times(a)), against \(times(b)) on other nights."
            case .feeling: what = "On \(nightsText) you woke up feeling \(feelingWord(a)), against \(feelingWord(b)) on other nights."
            }
            let end: String
            switch verdict {
            case .helped: end = "It works for you. Keep it."
            case .same: end = "No real difference yet."
            case .worse: end = "Not for you, it seems. Try something else."
            case .tooSoon: end = ""
            }
            return Result(id: tip, title: info.title, symbol: info.symbol, tried: triedNights.count, verdict: verdict,
                          line: what + " " + end, measure: measure, triedValue: a, otherValue: b)
        }
    }

    static func value(_ m: Measure, _ nights: [SleepNight], _ feelings: [UUID: MorningFeeling]) -> Double? {
        let xs: [Double]
        switch m {
        case .inBed: xs = nights.map(\.inBed)
        case .settle: xs = nights.compactMap(\.latency)
        case .restless: xs = nights.map { Double($0.soundPeriodCount) }
        case .feeling: xs = nights.compactMap { feelings[$0.id].map { Double($0.rawValue) } }
        }
        guard !xs.isEmpty else { return nil }
        return xs.reduce(0, +) / Double(xs.count)
    }

    static func times(_ x: Double) -> String {
        let n = Int(x.rounded())
        return n == 1 ? "once" : "\(n) times"
    }

    static func feelingWord(_ x: Double) -> String {
        (MorningFeeling(rawValue: Int(x.rounded())) ?? .okay).title.lowercased()
    }

    static func title(_ tip: String) -> String {
        switch tip {
        case "bedtime": return "Your bedtime"
        case "steady": return "One steady bedtime"
        case "settle": return "Screens down before bed"
        case "room": return "A quieter room"
        case "more": return "An earlier night"
        case "quality": return "No coffee after 2 PM"
        case "light": return "Morning daylight"
        default: return "Your change"
        }
    }

    static func symbol(_ tip: String) -> String {
        switch tip {
        case "bedtime": return "bed.double.fill"
        case "steady": return "metronome.fill"
        case "settle": return "iphone.slash"
        case "room": return "ear.fill"
        case "more": return "plus.circle.fill"
        case "quality": return "cup.and.saucer.fill"
        case "light": return "sun.max.fill"
        default: return "sparkles"
        }
    }
}
