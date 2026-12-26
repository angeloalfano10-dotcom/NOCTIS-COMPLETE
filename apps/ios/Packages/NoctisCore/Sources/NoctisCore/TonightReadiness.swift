import Foundation

/// "Ready for tonight": what the phone can truthfully say, before bed, about the next alarm. It only repeats what NOCTIS has
/// confirmed. It never promises that the alarm will ring.
public struct TonightReadiness: Equatable, Sendable {
    public struct Row: Equatable, Sendable {
        public var ok: Bool
        public var text: String
        public init(_ ok: Bool, _ text: String) {
            self.ok = ok
            self.text = text
        }
    }

    public let rows: [Row]
    public var ready: Bool { rows.allSatisfy(\.ok) }

    /// Nil outside the evening, without a linked NOCTIS, during a night, or with no alarm in the coming 18 hours.
    public static func build(
        now: Date,
        linked: Bool,
        reach: Reach,
        boardOffline: Bool,
        isTracking: Bool,
        nextRing: Date?,
        confirmedAt: Date?,
        unsentChanges: Bool,
        calendar: Calendar = .current
    ) -> TonightReadiness? {
        let hour = calendar.component(.hour, from: now)
        guard linked, !isTracking, hour >= 17 || hour < 4,
              let nextRing, nextRing > now, nextRing.timeIntervalSince(now) < 18 * 3600 else { return nil }

        let has = confirmedAt != nil && !unsentChanges
        let alarm = Row(has, has ? "NOCTIS has this alarm" : "This alarm hasn’t reached NOCTIS yet")

        let heard: Row
        if reach == .offline || boardOffline {
            heard = Row(false, "Can’t reach NOCTIS. Check its screen before you sleep")
        } else if reach == .checking {
            heard = Row(false, "Checking NOCTIS…")
        } else if reach == .online, let confirmedAt, now.timeIntervalSince(confirmedAt) < TonightPresentation.staleThreshold {
            heard = Row(true, "Heard from NOCTIS " + Words.ago(confirmedAt, now: now, calendar: calendar))
        } else {
            heard = Row(false, "Not heard from NOCTIS lately. Pull down to check")
        }
        return TonightReadiness(rows: [alarm, heard])
    }
}
