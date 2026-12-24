import Foundation

/// Sleep stages, estimated from what NOCTIS records: every 30 seconds, how loud the room was over its own quiet level and how
/// many short bursts it heard.
///
/// How: a hidden Markov model with four states. Stillness says awake or asleep; where the moment falls in a cycle of roughly
/// 90 minutes, and how far into the night, says which kind of sleep (deep early, REM late). It is an estimate, never a
/// measurement, and `confidence` says how good. `Tools/preview/stages.js` does the same sums; the tests hold the two together.
public enum SleepStages {
    /// One 30-second slot of what was heard.
    public struct Slot: Equatable, Sendable {
        public var level: Double
        public var bursts: Int

        public init(level: Double, bursts: Int) {
            self.level = level
            self.bursts = bursts
        }
    }

    public enum Confidence: String, Codable, Sendable {
        case low, medium, high

        public var title: String {
            switch self {
            case .low: return "Weak reading"
            case .medium: return "Fair reading"
            case .high: return "Clear reading"
            }
        }
    }

    public struct Estimate: Equatable, Sendable {
        /// One entry for every 30 seconds, nil where nothing was recorded.
        public var stages: [SleepStage?]
        /// Minutes in each stage.
        public var minutes: [SleepStage: Double]
        /// Minutes asleep: REM, light and deep together.
        public var asleep: Double
        /// Minutes until falling asleep, nil when the night could not be read.
        public var latency: Double?
        /// The slots each sleep cycle covers.
        public var cycles: [Range<Int>]
        /// This night's own cycle length, in minutes.
        public var cycle: Int
        /// The share of the night NOCTIS recorded, 0 to 1.
        public var coverage: Double
        public var confidence: Confidence
        public var reason: String

        /// Whether there was enough of a night to say anything about its stages.
        public var isReadable: Bool { latency != nil }

        /// Whether enough of the night was recorded to hold it against other nights.
        public var isWhole: Bool { coverage >= SleepStages.whole }

        /// `latency`, unless NOCTIS missed most of the time before it: then nobody knows how long falling asleep took.
        public var timeToSleep: Double? {
            guard let latency else { return nil }
            let before = stages.prefix(Int(latency * 2))
            return before.filter { $0 == nil }.count * 2 > before.count ? nil : latency
        }

        public func minutes(_ stage: SleepStage) -> Double { minutes[stage] ?? 0 }

        /// Neighbouring slots of one stage, joined.
        public var runs: [(stage: SleepStage?, slots: Range<Int>)] {
            var out: [(stage: SleepStage?, slots: Range<Int>)] = []
            for (i, s) in stages.enumerated() {
                if let last = out.last, last.stage == s {
                    out[out.count - 1].slots = last.slots.lowerBound..<(i + 1)
                } else {
                    out.append((s, i..<(i + 1)))
                }
            }
            return out
        }

        /// Times awake for a minute or more, after falling asleep and before getting up.
        public var wakes: Int {
            guard let latency else { return 0 }
            return runs.filter {
                $0.stage == .awake && $0.slots.count >= 2 && Double($0.slots.lowerBound) > latency * 2
                    && $0.slots.upperBound < stages.count - 2
            }.count
        }

        public static func == (a: Estimate, b: Estimate) -> Bool {
            a.stages == b.stages && a.asleep == b.asleep && a.latency == b.latency && a.cycles == b.cycles
                && a.cycle == b.cycle && a.coverage == b.coverage && a.confidence == b.confidence
        }
    }

    // MARK: The model

    /// The share of a night that has to be recorded before it is compared with others.
    static let whole = 0.8

    private static let slotMinutes = 0.5
    private static let none = -1e9
    /// Bursts to expect in a slot of each stage: awake, REM, light, deep.
    private static let rate = [2.2, 0.16, 0.42, 0.05]
    private static let order: [SleepStage] = [.awake, .rem, .light, .deep]

    /// From (row) to (column). From awake only into light sleep; REM and deep never touch.
    private static let move: [[Double]] = [
        [log(0.93), none, log(0.07), none],
        [log(0.012), log(0.958), log(0.03), none],
        [log(0.010), log(0.016), log(0.955), log(0.019)],
        [log(0.004), none, log(0.026), log(0.970)],
    ]

    /// How much was going on around each slot, smoothed over three and a half minutes.
    static func activity(_ slots: [Slot?]) -> [Double?] {
        let raw = slots.map { s in s.map { Double(min($0.bursts, 6)) + max(0, ($0.level - 10) / 5) } }
        let weights = [0.06, 0.1, 0.18, 0.32, 0.18, 0.1, 0.06]
        return raw.indices.map { i in
            var sum = 0.0, seen = 0.0
            for (j, w) in weights.enumerated() {
                let k = i + j - 3
                guard raw.indices.contains(k), let v = raw[k] else { continue }
                sum += v * w
                seen += w
            }
            return raw[i] == nil && seen < 0.3 ? nil : sum / seen
        }
    }

    /// The first moment followed by ten still minutes.
    static func onset(_ activity: [Double?]) -> Int? {
        var run = 0
        for (i, a) in activity.enumerated() {
            if let a, a < 0.7 { run += 1 } else { run = 0 }
            if run >= 20 { return i - 19 }
        }
        return nil
    }

    /// How likely each stage is this many minutes after falling asleep, from sleep's usual shape alone.
    private static func shape(_ minutes: Double, cycle: Double) -> [Double] {
        guard minutes >= 0 else { return [0, none, none, none] }
        let c = (minutes / cycle).rounded(.down), p = minutes / cycle - c
        func hump(_ x: Double, _ m: Double, _ w: Double) -> Double { exp(-((x - m) / w) * ((x - m) / w)) }
        let deep = 0.02 + 1.5 * hump(p, 0.38, 0.2) * exp(-c * 0.62)
        let rem = 0.012 + hump(p, 0.86, 0.1 + 0.03 * min(c, 4)) * min(1.1 + 0.5 * c, 2.6)
        let light = 0.5, awake = 0.03, sum = deep + rem + light + awake
        return [log(awake / sum), log(rem / sum), log(light / sum), log(deep / sum)]
    }

    private static func decode(_ act: [Double?], from: Int, cycle: Double) -> (out: [Int], total: Double) {
        let n = act.count
        var back = [UInt8](repeating: 0, count: n * 4)
        var score = [0, none, none, none]
        for i in 0..<n {
            let prior = shape(Double(i - from) * slotMinutes, cycle: cycle)
            var next = [0.0, 0, 0, 0]
            for to in 0..<4 {
                var best = 0, top = -Double.infinity
                for f in 0..<4 {
                    let v = score[f] + move[f][to]
                    if v > top { top = v; best = f }
                }
                back[i * 4 + to] = UInt8(best)
                let heard = act[i].map { 0.55 * ($0 * log(rate[to]) - rate[to]) } ?? 0
                next[to] = top + 0.2 * prior[to] + heard
            }
            score = next
        }
        var s = 0
        for k in 1..<4 where score[k] > score[s] { s = k }
        let total = score[s]
        var out = [Int](repeating: 0, count: n)
        for i in stride(from: n - 1, through: 0, by: -1) {
            out[i] = s
            s = Int(back[i * 4 + s])
        }
        return (out, total)
    }

    /// Blocks shorter than three minutes are more likely noise than sleep: they join what is before them. Waking keeps one minute.
    private static func tidy(_ stages: [Int]) -> [Int] {
        var out = stages
        var i = 0
        while i < out.count {
            var j = i
            while j < out.count, out[j] == out[i] { j += 1 }
            if i > 0, j - i < (out[i] == 0 ? 2 : 6) {
                for k in i..<j { out[k] = out[i - 1] }
            }
            i = j
        }
        return out
    }

    // MARK: Reading a night

    /// - Parameter cycle: what is already known about this person's cycle length, in minutes.
    public static func estimate(_ slots: [Slot?], cycle known: Int = 90) -> Estimate {
        let act = activity(slots)
        let seen = slots.lazy.filter { $0 != nil }.count
        let coverage = slots.isEmpty ? 0 : Double(seen) / Double(slots.count)
        guard let from = onset(act), seen >= 60 else {
            return Estimate(stages: slots.map { $0 == nil ? nil : .awake }, minutes: [.awake: Double(seen) * slotMinutes],
                            asleep: 0, latency: nil, cycles: [], cycle: known, coverage: coverage, confidence: .low,
                            reason: "There wasn’t enough still time to read.")
        }
        // The night's own cycle length, pulled towards what is already known about the person.
        var best: (score: Double, cycle: Int, out: [Int])?
        for c in stride(from: 75, through: 110, by: 5) {
            let d = decode(act, from: from, cycle: Double(c))
            let off = Double(c - known) / 9
            let score = d.total - 0.5 * off * off
            if best == nil || score > best!.score { best = (score, c, d.out) }
        }
        let chosen = best!
        let stages: [SleepStage?] = zip(tidy(chosen.out), slots).map { $1 == nil ? nil : order[$0] }
        var minutes: [SleepStage: Double] = [:]
        for case let s? in stages { minutes[s, default: 0] += slotMinutes }

        let noisy = Double(act.indices.filter { i in i > from && (act[i] ?? 0) > 1.2 }.count) / Double(slots.count)
        let confidence: Confidence = coverage < whole || noisy > 0.3 ? .low : .medium
        let reason = coverage < whole ? "NOCTIS missed part of the night."
            : noisy > 0.3 ? "The room was too busy to read clearly." : "Read from stillness and timing."
        let asleep = (minutes[.rem] ?? 0) + (minutes[.light] ?? 0) + (minutes[.deep] ?? 0)
        return Estimate(stages: stages, minutes: minutes, asleep: asleep, latency: Double(from) * slotMinutes,
                        cycles: cycles(stages, from: from, length: chosen.cycle), cycle: chosen.cycle, coverage: coverage,
                        confidence: confidence, reason: reason)
    }

    /// A cycle ends when its REM does.
    private static func cycles(_ stages: [SleepStage?], from: Int, length: Int) -> [Range<Int>] {
        var spans: [(Int, Int)] = []
        var start = from, last: Int?
        for i in from...stages.count {
            if i < stages.count, stages[i] == .rem { last = i; continue }
            if let l = last, i == stages.count || i - l > 24, l - start >= 90 {
                spans.append((start, l + 1))
                start = l + 1
                last = nil
            }
        }
        if stages.count - start >= 60 { spans.append((start, stages.count)) }
        // The first REM of a night is short and easily missed: a stretch as long as two cycles is two.
        return spans.flatMap { a, b -> [Range<Int>] in
            let k = max(1, Int((Double(b - a) * slotMinutes / Double(length)).rounded()))
            let step = Double(b - a) / Double(k)
            return (0..<k).map { i in
                (a + Int((step * Double(i)).rounded()))..<(a + Int((step * Double(i + 1)).rounded()))
            }
        }
    }

    /// A person's own cycle length: starts at 90 minutes and moves towards their nights, settled after about a week.
    public static func learn(_ nights: [Estimate]) -> Int {
        let good = nights.filter { $0.confidence != .low && $0.cycles.count >= 2 }.suffix(14)
        return Int((Double(270 + good.reduce(0) { $0 + $1.cycle }) / Double(3 + good.count)).rounded())
    }

    // MARK: Waking

    /// The times that fall between two cycles for someone in bed at `bed`, for this many cycles.
    public static func easyWake(bed: Date, latency: Double = 15, cycle: Int = 90, cycles: Int) -> Date {
        bed.addingTimeInterval((latency + Double(cycles * cycle)) * 60)
    }

    /// The latest end of a cycle inside the `window` minutes before `alarm`, nil when none falls there.
    public static func wake(bed: Date, latency: Double = 15, cycle: Int = 90, alarm: Date, window: Double) -> (at: Date, cycles: Int)? {
        for k in stride(from: 8, to: 1, by: -1) {
            let end = easyWake(bed: bed, latency: latency, cycle: cycle, cycles: k)
            if end <= alarm, end >= alarm.addingTimeInterval(-window * 60) { return (end, k) }
        }
        return nil
    }
}

extension SleepNight {
    /// One entry for every 30 seconds from bed to morning, nil where NOCTIS recorded nothing.
    public var stageSlots: [SleepStages.Slot?] {
        var out = [SleepStages.Slot?](repeating: nil, count: totalSlotCount)
        for r in roomReadings {
            let i = Int((r.start.timeIntervalSince(start) / SleepEpoch.seconds).rounded())
            if out.indices.contains(i) { out[i] = .init(level: r.level, bursts: r.movements) }
        }
        return out
    }

    public func estimatedStages(cycle: Int = 90) -> SleepStages.Estimate { SleepStages.estimate(stageSlots, cycle: cycle) }
}
