import Foundation
import Observation

/// Where tracked nights are kept: a file on this phone only, never sent anywhere.
public protocol SleepStoring: Sendable {
    func loadNights() -> [SleepNight]
    func saveNights(_ nights: [SleepNight]) throws
    /// The night being tracked, saved every few minutes so a night survives the app being closed.
    func loadCurrent() -> SleepNight?
    func saveCurrent(_ night: SleepNight?) throws
    func clear()
}

/// The nights the phone has tracked. Runs on the main actor for the screens.
@MainActor
@Observable
public final class SleepBook {
    /// Newest first.
    public private(set) var nights: [SleepNight] = []
    /// The night shown when there is nothing real yet, in the preview.
    public private(set) var showsSamples = false

    /// How many nights are kept. Older ones go.
    public static let keep = 90

    @ObservationIgnored private let store: any SleepStoring

    public init(store: any SleepStoring, samples: [SleepNight] = []) {
        self.store = store
        if samples.isEmpty {
            nights = store.loadNights().sorted { $0.start > $1.start }
        } else {
            nights = samples.sorted { $0.start > $1.start }
            showsSamples = true
        }
    }

    public var latest: SleepNight? { nights.first }

    /// The last seven nights, oldest first, for the week chart.
    public func week(endingOn day: Date, calendar: Calendar = .current) -> [(day: Date, night: SleepNight?)] {
        let end = calendar.startOfDay(for: day)
        return (0..<7).reversed().map { back in
            let d = calendar.date(byAdding: .day, value: -back, to: end) ?? end
            let night = nights.first { n in calendar.isDate(n.wakeDay(calendar: calendar), inSameDayAs: d) }
            return (d, night)
        }
    }

    public func add(_ night: SleepNight) {
        guard !showsSamples else { return }
        // Deduplicate by UUID or matching session start timestamp so replayed imports (#14) never create duplicates.
        if let existing = nights.first(where: { $0.id == night.id || abs($0.start.timeIntervalSince(night.start)) < 1 }) {
            if existing.observedSlotCount > night.observedSlotCount { return }
        }
        nights.removeAll { $0.id == night.id || abs($0.start.timeIntervalSince(night.start)) < 1 }
        nights.insert(night, at: 0)
        nights.sort { $0.start > $1.start }
        if nights.count > Self.keep { nights.removeLast(nights.count - Self.keep) }
        try? store.saveNights(nights)
    }

    public func delete(_ id: UUID) {
        guard !showsSamples else { return }
        nights.removeAll { $0.id == id }
        try? store.saveNights(nights)
    }

    /// Keeps the night in progress, or forgets it once it is finished.
    public func keepInProgress(_ night: SleepNight?) {
        guard !showsSamples else { return }
        try? store.saveCurrent(night)
    }

    /// A night that was being tracked when the app last closed. Asking forgets it.
    public func takeInProgress() -> SleepNight? {
        guard !showsSamples, let night = store.loadCurrent() else { return nil }
        try? store.saveCurrent(nil)
        return night
    }

    /// Forgets every night (account deletion, or the owner asked).
    public func eraseAll() {
        nights = []
        guard !showsSamples else { return }
        store.clear()
    }
}

extension SleepNight {
    /// The day the night belongs to: the morning it ended.
    public func wakeDay(calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: end)
    }
}

/// Keeps nothing: for tests and for builds that shouldn't write.
public final class MemorySleepStore: SleepStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var nights: [SleepNight] = []
    private var current: SleepNight?

    public init(nights: [SleepNight] = []) {
        self.nights = nights
    }

    public func loadNights() -> [SleepNight] { lock.withLock { nights } }
    public func saveNights(_ n: [SleepNight]) throws { lock.withLock { nights = n } }
    public func loadCurrent() -> SleepNight? { lock.withLock { current } }
    public func saveCurrent(_ n: SleepNight?) throws { lock.withLock { current = n } }
    public func clear() { lock.withLock { nights = []; current = nil } }
}

// MARK: - Invented nights, for the preview

public enum SampleSleep {
    /// A plausible night: in bed at 23:20, asleep by about 23:40, a few stirs, snoring for a while in the early hours, a light
    /// moment at 6:48 inside the alarm's window, when NOCTIS was told to wake you. Deterministic, so pictures are the same every run.
    public static func night(endingOn day: Date, calendar: Calendar = .current, seed: UInt64 = 7, sample: Bool = true) -> SleepNight {
        var rng = SplitMix64(seed: seed)
        let morning = calendar.startOfDay(for: day)
        let start = morning.addingTimeInterval(-40 * 60)           // 23:20 the evening before
        let end = morning.addingTimeInterval(6 * 3600 + 48 * 60)   // 6:48
        let count = Int(end.timeIntervalSince(start) / SleepEpoch.seconds)
        var epochs: [SleepEpoch] = []
        for i in 0..<count {
            let t = start.addingTimeInterval(Double(i) * SleepEpoch.seconds)
            let minute = Double(i) / 2
            var e = SleepEpoch(start: t, level: 2 + rng.unit() * 3)
            if minute < 18 {
                e.movements = Int(rng.unit() * 4) + 1                 // settling in
            } else {
                let cyclePhase = (minute - 18).truncatingRemainder(dividingBy: 90) / 90
                if cyclePhase > 0.92 || cyclePhase < 0.03 { e.movements = rng.unit() < 0.5 ? 2 : 1 }   // between cycles
                else if cyclePhase > 0.78 { e.movements = rng.unit() < 0.25 ? 1 : 0 }               // dreaming twitches
                else if rng.unit() < 0.03 { e.movements = 1 }
            }
            if minute > 150 && minute < 195 && rng.unit() < 0.7 { e.sounds = [.snoring]; e.level += 5 }
            if abs(minute - 262) < 4 { e.movements = 3 }                // a short waking around 3:42
            if minute > 444 { e.movements = 2 }                         // stirring at the end
            epochs.append(e)
        }
        return SleepNight(id: UUID(uuidString: String(format: "00000000-0000-0000-0000-%012llx", seed)) ?? UUID(),
                          start: start, end: end, epochs: epochs, lightWake: end, sample: sample)
    }

    /// Two weeks of sample nights ending on the given morning, so weekly comparison has a preceding week.
    public static func week(endingOn day: Date, calendar: Calendar = .current) -> [SleepNight] {
        fullWeek(endingOn: day, calendar: calendar)
    }

    /// Full 14-day sample fixture (7 current + 7 preceding) for weekly sleep review & previews.
    public static func fullWeek(endingOn day: Date, calendar: Calendar = .current) -> [SleepNight] {
        (0..<14).map { back in
            let d = calendar.date(byAdding: .day, value: -back, to: day) ?? day
            var n = night(endingOn: d, calendar: calendar, seed: UInt64(7 + back))
            let shifts = [0, 25, -15, 40, 10, -30, 55, 15, -20, 35, 5, -10, 45, 20]
            let shift = Double(shifts[back]) * 60
            n = SleepNight(id: n.id, start: n.start.addingTimeInterval(shift), end: n.end,
                           epochs: n.epochs.map { var e = $0; e.start = e.start.addingTimeInterval(shift); return e }
                               .filter { $0.start < n.end },
                           lightWake: n.lightWake, sample: true)
            return n
        }
    }

    /// Partial week fixture with only 6 h and 8 h valid nights (expected 7 h average, limited-data comparison).
    public static func partialWeek(endingOn day: Date, calendar: Calendar = .current) -> [SleepNight] {
        let morning = calendar.startOfDay(for: day)
        let wakeOne = morning.addingTimeInterval(7 * 3600)
        let wakeTwo = (calendar.date(byAdding: .day, value: -2, to: morning) ?? morning).addingTimeInterval(7 * 3600)
        return [
            SleepNightFixtures.quietNight(start: wakeOne.addingTimeInterval(-6 * 3600), quietHours: 6),
            SleepNightFixtures.quietNight(start: wakeTwo.addingTimeInterval(-8 * 3600), quietHours: 8),
        ]
    }

    public static func emptyWeek() -> [SleepNight] { [] }
}
