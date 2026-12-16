import Foundation

/// Documented local date rule for weekly sleep reviews:
/// Each completed night belongs to the local calendar date (`year`, `month`, `day`) on which the session ended (`night.end`)
/// in the owner's active `Calendar`. Stepping across days uses `Calendar.date(byAdding: .day, ...)` so midnight crossings,
/// daylight-saving changes, and time-zone changes group accurately.
public enum WakeDateRule {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> DateComponents {
        calendar.dateComponents([.year, .month, .day], from: date)
    }

    public static func startOfDay(for date: Date, calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: date)
    }
}

public enum WeekComparison: Equatable, Sendable {
    case compared(deltaSeconds: TimeInterval, previousAverage: TimeInterval, previousNights: Int)
    case limitedData(reason: String)
}

public struct WeeklyDayEntry: Equatable, Sendable, Identifiable {
    public let date: Date
    public let night: SleepNight?
    public var id: Date { date }

    public var estimatedRest: TimeInterval { night?.observedQuietTime ?? 0 }
    public var isMissing: Bool { night == nil }
}

/// Seven-day summary of NOCTIS room-sound observations, excluding missing nights from averages.
public struct WeeklySleepReview: Equatable, Sendable {
    public static let minimumNightsForComparison = 3

    public let endDate: Date
    public let days: [WeeklyDayEntry]
    public let validNightsCount: Int
    public let missingNightsCount: Int
    public let averageEstimatedDuration: TimeInterval?
    public let bedtimeConsistencyMinutes: Int?
    public let totalDisturbances: Int
    public let totalMissingDuration: TimeInterval
    public var totalSoundPeriods: Int {
        days.compactMap(\.night).reduce(0) { $0 + $1.soundPeriodCount }
    }
    public let comparison: WeekComparison
    public let neutralSuggestion: String

    /// Groups valid completed nights into the 7-day window ending on `endingOn` (inclusive) and compares with the
    /// immediately preceding 7-day window. Duplicate imports mapping to the same night or local wake date are deduplicated.
    public static func build(
        from nights: [SleepNight],
        endingOn: Date,
        calendar: Calendar = .current
    ) -> WeeklySleepReview {
        let currentEnd = calendar.startOfDay(for: endingOn)
        let currentDates: [Date] = (0..<7).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: currentEnd)
        }
        let previousEnd = calendar.date(byAdding: .day, value: -7, to: currentEnd) ?? currentEnd
        let previousDates: [Date] = (0..<7).reversed().compactMap { back in
            calendar.date(byAdding: .day, value: -back, to: previousEnd)
        }

        // Filter before aggregating: the history may contain 90 full 16-hour reports.
        let firstDay = previousDates.first ?? previousEnd
        let dayAfter = calendar.date(byAdding: .day, value: 1, to: currentEnd) ?? currentEnd
        let deduped = deduplicate(nights.filter { $0.end >= firstDay && $0.end < dayAfter })
        let currentByDay = mapByWakeDay(deduped, calendar: calendar)

        let entries = currentDates.map { day -> WeeklyDayEntry in
            let key = WakeDateRule.dayKey(for: day, calendar: calendar)
            let night = currentByDay[key]
            return WeeklyDayEntry(date: day, night: night)
        }

        let validCurrent = entries.compactMap(\.night)
        let validPrevious = previousDates.compactMap { day -> SleepNight? in
            currentByDay[WakeDateRule.dayKey(for: day, calendar: calendar)]
        }

        let average = validCurrent.isEmpty
            ? nil
            : validCurrent.map(\.observedQuietTime).reduce(0, +) / Double(validCurrent.count)
        let consistency = SleepTrend.bedtimeSpread(validCurrent, calendar: calendar).map { Int($0.rounded()) }
        let disturbances = validCurrent.reduce(0) { $0 + $1.disturbanceCount }
        let missingSeconds = validCurrent.reduce(0.0) { $0 + $1.missingDuration }

        let comparison: WeekComparison
        if validCurrent.count >= minimumNightsForComparison,
           validPrevious.count >= minimumNightsForComparison,
           let avg = average {
            let prevAvg = validPrevious.map(\.observedQuietTime).reduce(0, +) / Double(validPrevious.count)
            comparison = .compared(
                deltaSeconds: avg - prevAvg,
                previousAverage: prevAvg,
                previousNights: validPrevious.count
            )
        } else if validCurrent.isEmpty {
            comparison = .limitedData(reason: "No nights with enough readings this week.")
        } else if validCurrent.count < minimumNightsForComparison {
            comparison = .limitedData(reason: "At least 3 qualifying nights are needed in each week.")
        } else {
            comparison = .limitedData(reason: "The previous week had fewer than 3 qualifying nights.")
        }

        let suggestion = makeSuggestion(
            validNights: validCurrent,
            consistencyMinutes: consistency,
            comparison: comparison
        )

        return WeeklySleepReview(
            endDate: currentEnd,
            days: entries,
            validNightsCount: validCurrent.count,
            missingNightsCount: 7 - validCurrent.count,
            averageEstimatedDuration: average,
            bedtimeConsistencyMinutes: consistency,
            totalDisturbances: disturbances,
            totalMissingDuration: missingSeconds,
            comparison: comparison,
            neutralSuggestion: suggestion
        )
    }

    private static func deduplicate(_ nights: [SleepNight]) -> [SleepNight] {
        var bySession: [String: SleepNight] = [:]
        for night in nights where night.isValidForReview {
            let startStamp = Int(night.start.timeIntervalSince1970.rounded())
            let sessionKey = "\(startStamp)"
            if let existing = bySession[sessionKey] {
                if night.observedSlotCount > existing.observedSlotCount
                    || (night.observedSlotCount == existing.observedSlotCount && night.end > existing.end) {
                    bySession[sessionKey] = night
                }
            } else {
                bySession[sessionKey] = night
            }
        }
        return Array(bySession.values).sorted { $0.end > $1.end }
    }

    private static func mapByWakeDay(_ nights: [SleepNight], calendar: Calendar) -> [DateComponents: SleepNight] {
        var result: [DateComponents: SleepNight] = [:]
        for night in nights {
            let key = WakeDateRule.dayKey(for: night.end, calendar: calendar)
            if let existing = result[key] {
                // Do not cherry-pick the quietest session on a day with multiple reports.
                if night.observedDuration > existing.observedDuration
                    || (night.observedDuration == existing.observedDuration && night.end > existing.end) {
                    result[key] = night
                }
            } else {
                result[key] = night
            }
        }
        return result
    }

    private static func makeSuggestion(
        validNights: [SleepNight],
        consistencyMinutes: Int?,
        comparison: WeekComparison
    ) -> String {
        if validNights.isEmpty {
            return "Keep NOCTIS powered and track a full session to build your weekly summary."
        }
        if validNights.count < minimumNightsForComparison {
            return "Track a few more nights this week to unlock a fuller weekly comparison."
        }
        if let consistencyMinutes, consistencyMinutes > 45 {
            return "Your start times varied by about \(consistencyMinutes) min across valid nights. A steadier start window makes week-to-week averages clearer."
        }
        if case .compared(let delta, _, _) = comparison, delta <= -30 * 60 {
            return "Shorter sessions or gaps can reduce recorded quiet time. Compare coverage before drawing conclusions."
        }
        // Duration alone says nothing about consistency, sleep quality or awakenings.
        return "Keep tracking nights with NOCTIS in the same spot so weekly patterns stay comparable."
    }
}
