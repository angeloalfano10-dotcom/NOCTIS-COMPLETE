import Foundation

/// The six explicit states modeled for the Tonight tab (#02).
public enum TonightStateKind: String, CaseIterable, Equatable, Sendable {
    case morning
    case evening
    case activeTracking
    case noAlarm
    case stale
    case disconnected
}

public enum TonightPrimaryAction: Equatable, Sendable {
    case startSleep
    case returnToSleepMode
    case setAlarm
    case refreshDevice
    case linkDevice
    case reviewLastNight

    public var title: String {
        switch self {
        case .startSleep: return "Start sleep on NOCTIS"
        case .returnToSleepMode: return "Return to sleep mode"
        case .setAlarm: return "Set an alarm"
        case .refreshDevice: return "Try again"
        case .linkDevice: return "Link NOCTIS"
        case .reviewLastNight: return "Open Sleep review"
        }
    }
}

/// Preview fixture for Angelo's #1 ("Plan bedtime around tomorrow") handoff.
public struct BedtimeSuggestionFixture: Equatable, Sendable {
    public enum Choice: String, Equatable, Sendable { case pending, accepted, adjusted, keptCurrent }

    public let eventTitle: String
    public let eventStartText: String
    public let travelMinutes: Int
    public let prepMinutes: Int
    public let sleepGoalHours: Int
    public let expectedWakeText: String
    public let expectedBedtimeText: String
    public let previousDayLabel: String
    public var choice: Choice

    public init(
        eventTitle: String = "Morning lecture",
        eventStartText: String = "08:30",
        travelMinutes: Int = 30,
        prepMinutes: Int = 45,
        sleepGoalHours: Int = 8,
        expectedWakeText: String = "07:15",
        expectedBedtimeText: String = "23:15",
        previousDayLabel: String = "previous day",
        choice: Choice = .pending
    ) {
        self.eventTitle = eventTitle
        self.eventStartText = eventStartText
        self.travelMinutes = travelMinutes
        self.prepMinutes = prepMinutes
        self.sleepGoalHours = sleepGoalHours
        self.expectedWakeText = expectedWakeText
        self.expectedBedtimeText = expectedBedtimeText
        self.previousDayLabel = previousDayLabel
        self.choice = choice
    }

    public var explanation: String {
        "Event \(eventStartText) − \(travelMinutes) min travel − \(prepMinutes) min prep = \(expectedWakeText) wake; − \(sleepGoalHours) h sleep = \(expectedBedtimeText) (\(previousDayLabel))."
    }

    /// Reference sample fixture for Task #01 handoff verification.
    public static let sample = BedtimeSuggestionFixture()
}

/// Pure view-model snapshot driving the single Tonight status/action card without competing cards.
public struct TonightPresentation: Equatable, Sendable {
    public static let staleThreshold: TimeInterval = 30 * 60

    public let kind: TonightStateKind
    public let statusSummary: String
    public let nextWakeDateText: String?
    public let nextWakeTimeText: String?
    public let wakeWindowText: String?
    public let lastConfirmedText: String?
    public let deviceStartGuide: String?
    public let primaryAction: TonightPrimaryAction
    public let canEditAlarm: Bool
    public let eyeMood: EyeMood
    public let accessibilityOverview: String

    public static func build(
        now: Date,
        linked: Bool,
        reach: Reach,
        boardOffline: Bool,
        bedside: Bool,
        isTracking: Bool,
        trackingStarted: Date?,
        nextAlarm: (alarm: DeviceAlarm, at: Date)?,
        alarmsLoaded: Bool,
        confirmedAt: Date?,
        hasPendingChanges: Bool,
        latestNight: SleepNight?,
        calendar: Calendar = .current
    ) -> TonightPresentation {
        let confirmedText = confirmedAt.map { "Last confirmed " + Words.ago($0, now: now, calendar: calendar) }
        let isOffline = !linked || reach == .offline || boardOffline
        let isStale: Bool = {
            if isOffline { return false }
            if !alarmsLoaded || reach == .checking { return true }
            // A change on its way to NOCTIS is not staleness: the button must not turn into Refresh while it saves.
            if hasPendingChanges { return false }
            if let confirmedAt, now.timeIntervalSince(confirmedAt) >= staleThreshold { return true }
            return false
        }()

        let hour = calendar.component(.hour, from: now)
        let isMorning = hour >= 5 && hour < 12

        let wakeTime = nextAlarm.map { formatTime($0.at, calendar: calendar) }
        let wakeDate = nextAlarm.map { formatDate($0.at, now: now, calendar: calendar) }
        let windowText: String? = nextAlarm.flatMap { item in
            guard item.alarm.window > 0 else { return nil }
            let earliest = item.at.addingTimeInterval(-Double(item.alarm.window) * 60)
            return "Window from \(formatTime(earliest, calendar: calendar)) (\(item.alarm.window) min)"
        }

        if isTracking {
            let elapsedText = trackingStarted.map { sleepDuration(max(0, now.timeIntervalSince($0))) } ?? "Active"
            let overview = "Device online and actively tracking sleep (\(elapsedText)). "
                + (wakeTime.map { "Next alarm \($0), \(wakeDate ?? "")." } ?? "No alarm set.")
            return TonightPresentation(
                kind: .activeTracking,
                statusSummary: "Sleep tracking active on NOCTIS (\(elapsedText))",
                nextWakeDateText: wakeDate,
                nextWakeTimeText: wakeTime,
                wakeWindowText: windowText,
                lastConfirmedText: confirmedText,
                deviceStartGuide: nil,
                primaryAction: .returnToSleepMode,
                canEditAlarm: alarmsLoaded && !isOffline,
                eyeMood: .sleep,
                accessibilityOverview: overview
            )
        }

        if isOffline {
            let reason = !linked
                ? "NOCTIS is not linked to this phone."
                : "NOCTIS is offline and unreachable."
            let guide = "To start sleep without Wi-Fi, swipe down on NOCTIS and tap Start sleep. Saved alarms still ring on the device."
            let a11yAlarm = wakeTime.map { " Last known alarm \($0), \(wakeDate ?? "")." } ?? " No cached alarm."
            return TonightPresentation(
                kind: .disconnected,
                statusSummary: reason,
                nextWakeDateText: wakeDate,
                nextWakeTimeText: wakeTime,
                wakeWindowText: windowText,
                lastConfirmedText: confirmedText,
                deviceStartGuide: guide,
                primaryAction: linked ? .refreshDevice : .linkDevice,
                canEditAlarm: false,
                eyeMood: .sleep,
                accessibilityOverview: "Device offline. \(reason)\(a11yAlarm) \(confirmedText ?? "")"
            )
        }

        if isStale {
            let checking = reach == .checking
            let summary = checking ? "Checking NOCTIS…"
                : hasPendingChanges ? "Changes are waiting to sync with NOCTIS."
                : "Alarm status may be out of date. Refresh to confirm."
            let guide = bedside || checking ? nil : "Swipe down on NOCTIS to start sleep directly on the device."
            return TonightPresentation(
                kind: .stale,
                statusSummary: summary,
                nextWakeDateText: wakeDate,
                nextWakeTimeText: wakeTime,
                wakeWindowText: windowText,
                lastConfirmedText: confirmedText,
                deviceStartGuide: guide,
                // While checking, the button that was there stays put.
                primaryAction: checking && bedside ? (nextAlarm == nil && alarmsLoaded ? .setAlarm : .startSleep) : .refreshDevice,
                canEditAlarm: alarmsLoaded,
                eyeMood: .rest,
                accessibilityOverview: "\(checking ? "Checking NOCTIS." : "Device status unconfirmed or stale.") \(wakeTime.map { "Cached alarm \($0), \(wakeDate ?? "")." } ?? "Alarms not yet confirmed.") \(confirmedText ?? "")"
            )
        }

        if nextAlarm == nil {
            return TonightPresentation(
                kind: .noAlarm,
                statusSummary: "NOCTIS is online with no alarm scheduled.",
                nextWakeDateText: nil,
                nextWakeTimeText: nil,
                wakeWindowText: nil,
                lastConfirmedText: confirmedText,
                deviceStartGuide: nil,
                primaryAction: .setAlarm,
                canEditAlarm: true,
                eyeMood: .rest,
                accessibilityOverview: "Device online. No alarm is set on NOCTIS. \(confirmedText ?? "")"
            )
        }

        if isMorning {
            let nightLine: String
            if let latestNight, latestNight.hasObservedData {
                nightLine = "In bed last night: \(sleepDuration(latestNight.inBed))"
            } else {
                nightLine = "Good morning. Next scheduled wake is confirmed."
            }
            return TonightPresentation(
                kind: .morning,
                statusSummary: nightLine,
                nextWakeDateText: wakeDate,
                nextWakeTimeText: wakeTime,
                wakeWindowText: windowText,
                lastConfirmedText: confirmedText,
                deviceStartGuide: nil,
                primaryAction: latestNight != nil ? .reviewLastNight : .startSleep,
                canEditAlarm: true,
                eyeMood: .rest,
                accessibilityOverview: "Morning summary. Device online. Next wake \(wakeTime ?? ""), \(wakeDate ?? ""). \(confirmedText ?? "")"
            )
        }

        // Default confirmed evening state
        return TonightPresentation(
            kind: .evening,
            statusSummary: bedside ? "NOCTIS is ready at your bedside." : "Swipe down on NOCTIS to start sleep on the device.",
            nextWakeDateText: wakeDate,
            nextWakeTimeText: wakeTime,
            wakeWindowText: windowText,
            lastConfirmedText: confirmedText,
            deviceStartGuide: bedside ? nil : "Swipe down on NOCTIS to start sleep offline, then open the app in the morning to sync.",
            primaryAction: bedside ? .startSleep : .refreshDevice,
            canEditAlarm: true,
            eyeMood: .rest,
            accessibilityOverview: "Evening ready. Device online. Next wake \(wakeTime ?? ""), \(wakeDate ?? ""). \(confirmedText ?? "")"
        )
    }

    private static func formatTime(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateStyle = .none
        f.timeStyle = .short
        return f.string(from: date)
    }

    private static func formatDate(_ date: Date, now: Date, calendar: Calendar) -> String {
        if calendar.isDate(date, inSameDayAs: now) {
            return "Today"
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            let f = DateFormatter()
            f.calendar = calendar
            f.timeZone = calendar.timeZone
            f.dateFormat = "d MMM"
            return "Tomorrow · " + f.string(from: date)
        }
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.dateFormat = "EEE d MMM"
        return f.string(from: date)
    }
}
