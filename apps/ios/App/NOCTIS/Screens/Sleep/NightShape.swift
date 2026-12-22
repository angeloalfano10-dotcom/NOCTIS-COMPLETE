import SwiftUI
import NoctisCore

/// One night worked out once, ready to draw and to feel: the height of every reading, the ridges, the gaps, the hours and the
/// sky above them. Positions along the night go from 0 (bedtime) to 1 (getting up); heights from 0 (silent) to 1 (loud).
/// A class, so the drawings can tell at a glance that nothing has changed.
@MainActor
final class NightShape {
    struct Dot {
        let x: Double
        let y: Double
    }

    struct Hour {
        let x: Double
        let date: Date
    }

    struct Star {
        let x: Double
        let y: Double
        let size: Double
        let light: Double
    }

    /// Readings at or above this were louder than the room's own level, or had a burst. Calm ones always stay under it.
    static let loudLine = 0.42

    let start: Date
    let inBed: TimeInterval
    /// One per 30 seconds; below zero where no reading came through.
    let heights: [Double]
    let loud: [Bool]
    let observed: Int

    /// The night's own line, and the same readings averaged over ten and forty minutes for the hills behind it. One list of
    /// dots for each stretch with readings, so nothing is ever drawn across a gap.
    let near: [[Dot]]
    let middle: [[Dot]]
    let far: [[Dot]]
    let peaks: [Dot]
    let gaps: [ClosedRange<Double>]
    let hours: [Hour]
    let sky: [Gradient.Stop]
    let stars: [Star]

    var count: Int { heights.count }

    // MARK: Once per night

    private struct Key: Hashable {
        let id: UUID
        let start: Date
        let end: Date
        let readings: Int
    }

    private static var kept: [Key: NightShape] = [:]

    static func of(_ night: SleepNight) -> NightShape {
        let key = Key(id: night.id, start: night.start, end: night.end, readings: night.epochs.count)
        if let shape = kept[key] { return shape }
        if kept.count > 100 { kept.removeAll() }
        let shape = NightShape(night)
        kept[key] = shape
        return shape
    }

    private init(_ night: SleepNight) {
        let slots = night.totalSlotCount
        let span = max(night.inBed, 1)
        var heights = [Double](repeating: -1, count: slots)
        var loud = [Bool](repeating: false, count: slots)
        var observed = 0
        for reading in night.roomReadings {
            let i = Int((reading.start.timeIntervalSince(night.start) / SleepEpoch.seconds).rounded())
            guard heights.indices.contains(i) else { continue }
            heights[i] = Self.height(reading)
            loud[i] = !reading.isQuietRoomSample
            observed += 1
        }

        var near: [[Dot]] = [], middle: [[Dot]] = [], far: [[Dot]] = []
        var gaps: [ClosedRange<Double>] = []
        // At most about 180 dots across, however long the night.
        let step = max(1, (slots + 179) / 180)
        var i = 0
        while i < slots {
            let missing = heights[i] < 0
            var j = i
            while j < slots, (heights[j] < 0) == missing { j += 1 }
            if missing {
                let from = Double(i) * SleepEpoch.seconds / span
                gaps.append(min(from, 1)...min(1, max(from, Double(j) * SleepEpoch.seconds / span)))
            } else {
                let run = Array(heights[i..<j])
                near.append(Self.dots(run, from: i, step: step, span: span, lift: 0, gain: 1, peaks: true))
                middle.append(Self.dots(Self.averaged(run, over: 10), from: i, step: step, span: span, lift: 0.12, gain: 0.95, peaks: false))
                far.append(Self.dots(Self.averaged(run, over: 40), from: i, step: step * 2, span: span, lift: 0.25, gain: 0.9, peaks: false))
            }
            i = j
        }

        start = night.start
        inBed = night.inBed
        self.heights = heights
        self.loud = loud
        self.observed = observed
        self.near = near
        self.middle = middle
        self.far = far
        self.gaps = gaps
        peaks = Array(near.flatMap { $0 }.filter { $0.y > 0.5 }.sorted { $0.y > $1.y }.prefix(14))
        hours = Self.hours(from: night.start, span: night.inBed)
        sky = Self.sky(from: night.start, span: night.inBed)
        stars = Self.stars(from: night.start, span: night.inBed)
    }

    /// Calm readings sit between 0.06 and 0.32, louder ones between 0.42 and 1.
    private static func height(_ reading: SleepEpoch) -> Double {
        let level = max(0, reading.level)
        if reading.isQuietRoomSample { return 0.06 + 0.26 * min(level / SleepEpoch.quietLevelThreshold, 1) }
        return min(1, loudLine + 0.3 * min(level / 24, 1) + 0.28 * Double(min(reading.movements, 6)) / 6)
    }

    /// The mean of the readings within `reach` slots either side.
    private static func averaged(_ values: [Double], over reach: Int) -> [Double] {
        var sums = [0.0]
        sums.reserveCapacity(values.count + 1)
        for v in values { sums.append(sums[sums.count - 1] + v) }
        return values.indices.map { i -> Double in
            let a = max(0, i - reach), b = min(values.count, i + reach + 1)
            return (sums[b] - sums[a]) / Double(b - a)
        }
    }

    private static func dots(_ values: [Double], from first: Int, step: Int, span: TimeInterval,
                             lift: Double, gain: Double, peaks: Bool) -> [Dot] {
        func x(_ slot: Double) -> Double { min(1, (Double(first) + slot) * SleepEpoch.seconds / span) }
        var out: [Dot] = []
        var i = 0
        while i < values.count {
            let j = min(i + step, values.count)
            let part = values[i..<j]
            let mean = part.reduce(0, +) / Double(part.count)
            let top = part.max() ?? mean
            // One loud moment among calm ones still shows.
            let y = peaks && top >= loudLine ? mean + (top - mean) * 0.75 : mean
            out.append(Dot(x: x(Double(i + j) / 2), y: lift + gain * y))
            i = j
        }
        guard let a = out.first, let b = out.last else { return [] }
        return [Dot(x: x(0), y: a.y)] + out + [Dot(x: x(Double(values.count)), y: b.y)]
    }

    private static func hours(from start: Date, span: TimeInterval) -> [Hour] {
        guard span > 0, let hour = Calendar.current.dateInterval(of: .hour, for: start) else { return [] }
        var out: [Hour] = []
        var at = hour.end
        while at.timeIntervalSince(start) < span {
            out.append(Hour(x: at.timeIntervalSince(start) / span, date: at))
            at = at.addingTimeInterval(3600)
        }
        return out
    }

    /// How light the sky is at an hour of the clock, 0 to 1: only a hint of when it was, not the weather.
    private static func daylight(_ date: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: date)
        let h = Double(c.hour ?? 0) + Double(c.minute ?? 0) / 60
        if h < 5 || h >= 21 { return 0 }
        if h < 8 { return (h - 5) / 3 }
        return h < 18 ? 1 : (21 - h) / 3
    }

    private static func sky(from start: Date, span: TimeInterval) -> [Gradient.Stop] {
        let night = (0.055, 0.075, 0.20), dusk = (0.27, 0.25, 0.44), day = (0.33, 0.44, 0.64)
        return (0...8).map { i -> Gradient.Stop in
            let x = Double(i) / 8
            let light = daylight(start.addingTimeInterval(span * x))
            let k = light < 0.5 ? light * 2 : (light - 0.5) * 2
            let a = light < 0.5 ? night : dusk, b = light < 0.5 ? dusk : day
            let color = Color(.sRGB, red: a.0 + (b.0 - a.0) * k, green: a.1 + (b.1 - a.1) * k, blue: a.2 + (b.2 - a.2) * k)
            return Gradient.Stop(color: color, location: x)
        }
    }

    private static func stars(from start: Date, span: TimeInterval) -> [Star] {
        var random = SplitMix64(seed: 41)
        return (0..<54).compactMap { _ -> Star? in
            let x = random.unit(), y = random.unit(), size = 0.5 + random.unit() * 1.1, light = 0.25 + random.unit() * 0.65
            let seen = light * (1 - daylight(start.addingTimeInterval(span * x)))
            return seen > 0.08 ? Star(x: x, y: y, size: size, light: seen) : nil
        }
    }

    // MARK: Reading it

    func slot(at x: Double) -> Int {
        guard count > 0 else { return 0 }
        return min(max(Int(x * inBed / SleepEpoch.seconds), 0), count - 1)
    }

    func date(ofSlot slot: Int) -> Date { start.addingTimeInterval(Double(slot) * SleepEpoch.seconds) }

    /// What the room was doing, in a word or two.
    func words(forSlot slot: Int) -> String {
        guard heights.indices.contains(slot), heights[slot] >= 0 else { return "no reading" }
        guard loud[slot] else { return "calm" }
        return heights[slot] >= 0.72 ? "loud" : "louder"
    }

    /// The height of the drawn line at `x`, or nil in a gap.
    func ridge(at x: Double) -> Double? {
        for run in near {
            guard let first = run.first, let last = run.last, x >= first.x, x <= last.x else { continue }
            guard let i = run.firstIndex(where: { $0.x >= x }), i > 0 else { return first.y }
            let a = run[i - 1], b = run[i]
            return b.x > a.x ? a.y + (b.y - a.y) * (x - a.x) / (b.x - a.x) : b.y
        }
        return nil
    }

    // MARK: A quarter of an hour at a time

    static let quarter = 30
    var quarters: Int { (count + Self.quarter - 1) / Self.quarter }

    private func slots(ofQuarter n: Int) -> Range<Int> {
        let from = min(max(n, 0) * Self.quarter, count)
        return from..<min(from + Self.quarter, count)
    }

    func centre(ofQuarter n: Int) -> Double {
        let part = slots(ofQuarter: n)
        guard inBed > 0 else { return 0 }
        return min(1, Double(part.lowerBound + part.upperBound) / 2 * SleepEpoch.seconds / inBed)
    }

    /// The loudest reading of that quarter, or nil when none came through.
    func loudest(ofQuarter n: Int) -> Double? {
        let top = heights[slots(ofQuarter: n)].max() ?? -1
        return top < 0 ? nil : top
    }

    func spoken(quarter n: Int) -> String {
        let part = slots(ofQuarter: n)
        let time = date(ofSlot: part.lowerBound).formatted(date: .omitted, time: .shortened)
        let missing = part.filter { heights[$0] < 0 }.count
        guard missing < part.count else { return "\(time), no readings" }
        let louder = part.filter { loud[$0] && ($0 == part.lowerBound || !loud[$0 - 1]) }.count
        let room = louder == 0 ? "calm" : louder == 1 ? "1 louder period" : "\(louder) louder periods"
        return "\(time), \(room)" + (missing > 0 ? ", some readings missing" : "")
    }
}
