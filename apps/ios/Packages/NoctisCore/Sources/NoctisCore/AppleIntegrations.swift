import Foundation

// MARK: - Next-alarm Widget Snapshot (Task #16)

public enum WidgetAlarmDisplayState: Equatable, Sendable {
    case unlinked
    case noAlarm(confirmedAt: Date?, offline: Bool, stale: Bool)
    case scheduled(
        ringAt: Date,
        localTimeText: String,
        boardTimeText: String?,
        dateText: String,
        timeZoneChanged: Bool,
        confirmedAt: Date,
        offline: Bool,
        stale: Bool
    )
}

/// Shared snapshot stored in the App Group (`group.tech.offhours.noctis`).
/// Never infers a live connection from cached data: `confirmedAt` and `offlineAtLastCheck` are preserved explicitly.
public struct NextAlarmSnapshot: Codable, Equatable, Sendable {
    public static let appGroup = "group.tech.offhours.noctis"
    public static let storageKey = "noctis.widget.nextAlarm.v1"
    public static let defaultStaleInterval: TimeInterval = 3600

    public var linked: Bool
    public var boardName: String
    public var nextRingAt: Date?
    public var alarmHour: Int?
    public var alarmMinute: Int?
    public var alarmTimeZoneID: String?
    public var windowMinutes: Int
    public var confirmedAt: Date?
    public var offlineAtLastCheck: Bool

    public init(
        linked: Bool = false,
        boardName: String = "NOCTIS",
        nextRingAt: Date? = nil,
        alarmHour: Int? = nil,
        alarmMinute: Int? = nil,
        alarmTimeZoneID: String? = nil,
        windowMinutes: Int = 0,
        confirmedAt: Date? = nil,
        offlineAtLastCheck: Bool = false
    ) {
        self.linked = linked
        self.boardName = boardName
        self.nextRingAt = nextRingAt
        self.alarmHour = alarmHour
        self.alarmMinute = alarmMinute
        self.alarmTimeZoneID = alarmTimeZoneID
        self.windowMinutes = windowMinutes
        self.confirmedAt = confirmedAt
        self.offlineAtLastCheck = offlineAtLastCheck
    }

    public static func decode(_ data: Data?) -> NextAlarmSnapshot {
        guard let data, let value = try? JSONDecoder().decode(NextAlarmSnapshot.self, from: data) else {
            return NextAlarmSnapshot()
        }
        return value
    }

    public func encoded() -> Data? {
        try? JSONEncoder().encode(self)
    }

    public func displayState(
        at now: Date = Date(),
        localTimeZone: TimeZone = .current,
        staleAfter: TimeInterval = defaultStaleInterval
    ) -> WidgetAlarmDisplayState {
        guard linked else { return .unlinked }
        let stale: Bool = {
            guard let confirmedAt else { return true }
            return now.timeIntervalSince(confirmedAt) >= staleAfter
        }()

        guard let ringAt = nextRingAt, let confirmedAt else {
            return .noAlarm(confirmedAt: confirmedAt, offline: offlineAtLastCheck, stale: stale)
        }

        var localCal = Calendar(identifier: .gregorian)
        localCal.timeZone = localTimeZone
        let localTime = formatTime(ringAt, calendar: localCal)
        let dateText = formatDate(ringAt, calendar: localCal)

        let tzChanged: Bool
        let boardTimeText: String?
        if let boardZoneID = alarmTimeZoneID,
           let boardTZ = TimeZone(identifier: boardZoneID),
           boardTZ.secondsFromGMT(for: ringAt) != localTimeZone.secondsFromGMT(for: ringAt) {
            tzChanged = true
            var boardCal = Calendar(identifier: .gregorian)
            boardCal.timeZone = boardTZ
            boardTimeText = formatTime(ringAt, calendar: boardCal) + " (\(boardTZ.abbreviation(for: ringAt) ?? boardZoneID))"
        } else {
            tzChanged = false
            boardTimeText = nil
        }

        let expired = ringAt <= now
        return .scheduled(
            ringAt: ringAt,
            localTimeText: localTime,
            boardTimeText: boardTimeText,
            dateText: dateText,
            timeZoneChanged: tzChanged,
            confirmedAt: confirmedAt,
            offline: offlineAtLastCheck,
            stale: stale || expired
        )
    }

    private func formatTime(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "HH:mm"
        return f.string(from: date)
    }

    private func formatDate(_ date: Date, calendar: Calendar) -> String {
        let f = DateFormatter()
        f.calendar = calendar
        f.timeZone = calendar.timeZone
        f.locale = Locale(identifier: "en_GB")
        f.dateFormat = "EEE d MMM"
        return f.string(from: date)
    }
}

// MARK: - Shortcut runner for an existing supported action (Task #16)

public enum ShortcutFailure: Error, Equatable, Sendable {
    case notLinked
    case sharingDisabled
    case disconnected
    case unsupportedOnDevice
    case refused(String)

    public var message: String {
        switch self {
        case .notLinked:
            return "NOCTIS isn’t linked. Open the app and link your device first."
        case .sharingDisabled:
            return "Sharing with NOCTIS is turned off. Review privacy in the app first."
        case .disconnected:
            return "NOCTIS is disconnected. Swipe down on NOCTIS to start sleep on the device."
        case .unsupportedOnDevice:
            return "Update your NOCTIS to start sleep from your phone."
        case .refused(let reason):
            let clean = reason.replacingOccurrences(of: "'", with: "’").trimmingCharacters(in: .whitespacesAndNewlines)
            return clean.isEmpty ? "NOCTIS couldn’t start sleep right now." : clean
        }
    }
}

public enum ShortcutActionRunner {
    @MainActor
    public static func startSleep(
        linked: Bool,
        sharingAllowed: Bool,
        reach: Reach,
        boardOffline: Bool,
        bedsideSupported: Bool,
        executeStart: () async throws -> Void
    ) async -> Result<String, ShortcutFailure> {
        guard linked else { return .failure(.notLinked) }
        guard sharingAllowed else { return .failure(.sharingDisabled) }
        guard reach != .offline, !boardOffline else { return .failure(.disconnected) }
        guard bedsideSupported else { return .failure(.unsupportedOnDevice) }

        do {
            try await executeStart()
            return .success("Started sleep tracking on NOCTIS.")
        } catch let error as BridgeError {
            switch error {
            case .offline, .noAnswer, .rateLimited:
                return .failure(.disconnected)
            case .notLinked, .forgotten:
                return .failure(.notLinked)
            case .refused(let reason):
                return .failure(.refused(reason))
            default:
                return .failure(.refused(error.message))
            }
        } catch {
            return .failure(.refused(error.localizedDescription))
        }
    }

    @MainActor
    public static func endSleep(
        linked: Bool,
        sharingAllowed: Bool,
        reach: Reach,
        boardOffline: Bool,
        activeNightStart: Date?,
        executeFinish: (Date) async throws -> Void
    ) async -> Result<String, ShortcutFailure> {
        guard linked else { return .failure(.notLinked) }
        guard sharingAllowed else { return .failure(.sharingDisabled) }
        guard reach != .offline, !boardOffline else { return .failure(.disconnected) }
        guard let start = activeNightStart else {
            return .failure(.refused("No active sleep session on NOCTIS."))
        }

        do {
            try await executeFinish(start)
            return .success("Ended sleep tracking on NOCTIS.")
        } catch let error as BridgeError {
            switch error {
            case .offline, .noAnswer, .rateLimited:
                return .failure(.disconnected)
            case .notLinked, .forgotten:
                return .failure(.notLinked)
            case .refused(let reason):
                return .failure(.refused(reason))
            default:
                return .failure(.refused(error.message))
            }
        } catch {
            return .failure(.refused(error.localizedDescription))
        }
    }
}

/// What Siri answers to "when is my alarm?". It only calls an alarm set when NOCTIS has just said so.
public enum NextAlarmAnswer {
    /// - Parameters:
    ///   - answering: NOCTIS answered just now, so `next` is what it really has.
    ///   - next: the next ring the app knows of, if any.
    ///   - time: a time of day the way the phone writes it.
    public static func words(linked: Bool, answering: Bool, next: Date?, now: Date, calendar: Calendar = .current,
                             time: (Date) -> String) -> String {
        guard linked else { return ShortcutFailure.notLinked.message }
        var when: String?
        if let next, next > now {
            let day = StageWords.day(of: next, from: now, calendar: calendar)
            let inSentence = day == "Today" || day == "Tomorrow" ? day.lowercased() : "on \(day)"
            when = "\(inSentence) at \(time(next))"
        }
        if answering {
            return when.map { "Your next NOCTIS alarm is \($0)." } ?? "NOCTIS has no alarm set."
        }
        return "NOCTIS isn’t answering, so I can’t check. "
            + (when.map { "The last alarm I saw was \($0)." } ?? "Open the app to look.")
    }
}

// MARK: - Optional external Health data (kept separate from NOCTIS room sound) (Task #06 & #16)

public enum HealthAccess: Equatable, Sendable {
    case unavailable
    case notAsked
    /// Authorization prompt was shown, but Apple Health returned no sleep samples (cannot distinguish denial from empty data).
    case requestedNoData
    case allowed
    case denied
}

/// External sleep summary read optionally from Apple Health. Kept completely distinct from NOCTIS room-sound nights.
public struct ExternalSleepSummary: Equatable, Sendable {
    public let sourceLabel: String
    public let start: Date
    public let end: Date
    public let asleepDuration: TimeInterval
    public let inBedDuration: TimeInterval

    /// Union of one kind of HealthKit interval within this NOCTIS session. Sleep stages
    /// and in-bed intervals are different kinds: never add them to one another.
    public static func coveredDuration(_ intervals: [DateInterval], from start: Date, to end: Date) -> TimeInterval {
        guard start < end else { return 0 }
        var cursor = start
        var result: TimeInterval = 0
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            let lower = max(cursor, interval.start)
            let upper = min(end, interval.end)
            guard upper > lower else { continue }
            result += upper.timeIntervalSince(lower)
            cursor = upper
            if cursor >= end { break }
        }
        return result
    }

    public init(sourceLabel: String = "Apple Health (external)", start: Date, end: Date, asleepDuration: TimeInterval, inBedDuration: TimeInterval) {
        self.sourceLabel = sourceLabel
        self.start = start
        self.end = end
        self.asleepDuration = asleepDuration
        self.inBedDuration = inBedDuration
    }
}

@MainActor
public protocol ExternalSleepSource: AnyObject {
    var access: HealthAccess { get }
    func requestAccess() async -> Bool
    func readSleepSummary(from start: Date, to end: Date) async -> ExternalSleepSummary?
}

@MainActor
public final class NoExternalSleepSource: ExternalSleepSource {
    public init() {}
    public var access: HealthAccess { .unavailable }
    public func requestAccess() async -> Bool { false }
    public func readSleepSummary(from start: Date, to end: Date) async -> ExternalSleepSummary? { nil }
}
