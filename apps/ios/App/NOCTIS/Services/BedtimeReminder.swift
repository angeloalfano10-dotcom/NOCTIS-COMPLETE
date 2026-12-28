import Foundation
import UIKit
import UserNotifications

/// One notification, 30 minutes before the bedtime someone chose to try. It repeats every evening until it is switched off, on the
/// Sleep page or in Settings.
@MainActor @Observable
final class BedtimeReminder {
    static let shared = BedtimeReminder()
    private static let key = "noctis.bedtimeReminder", minuteKey = "noctis.bedtimeReminder.minute"
    private static let id = "noctis.bedtime"
    private static let lastKey = "noctis.bedtimeReminder.last"
    static let lead = 30

    private(set) var on = false
    /// The bedtime it is set for, in minutes after midnight. Nil while it is off.
    private(set) var minute: Int?
    /// The last bedtime chosen, kept while the reminder is off so it can be turned on again.
    private(set) var lastMinute: Int?
    /// False once the person said no to notifications in Settings.
    private(set) var allowed = true

    init() {
        read()
        // Notifications may have been turned off, or on again, in the phone's Settings meanwhile.
        NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
            Task { @MainActor in await BedtimeReminder.shared.refresh() }
        }
    }

    private func read() {
        #if DEBUG
        if Demo.scenario != nil { return }
        #endif
        // Only a reminder that was given a bedtime is still one.
        let saved = UserDefaults.standard.bool(forKey: Self.key) ? UserDefaults.standard.object(forKey: Self.minuteKey) as? Int : nil
        minute = allowed ? saved : nil
        on = minute != nil
        lastMinute = UserDefaults.standard.object(forKey: Self.lastKey) as? Int ?? saved
    }

    /// Looks again at what is saved and at whether notifications are still allowed. It also ends what the preview pretended.
    func refresh() async {
        #if DEBUG
        if Demo.scenario != nil { return }
        #endif
        let status = await UNUserNotificationCenter.current().notificationSettings().authorizationStatus
        allowed = status != .denied
        read()
    }

    /// - Parameters:
    ///   - bedtime: minutes after midnight.
    ///   - pretend: only the button changes: nothing is scheduled and nothing is saved. The preview uses it.
    func set(_ wanted: Bool, bedtime: Int, pretend: Bool = false) async {
        var pretend = pretend
        #if DEBUG
        if Demo.scenario != nil { pretend = true }
        #endif
        if pretend {
            on = wanted
            minute = wanted ? bedtime : nil
            lastMinute = bedtime
            return
        }
        lastMinute = bedtime
        UserDefaults.standard.set(bedtime, forKey: Self.lastKey)
        guard wanted else { return turnOff() }
        let center = UNUserNotificationCenter.current()
        allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
        guard allowed else { return turnOff() }
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        UserDefaults.standard.set(true, forKey: Self.key)
        UserDefaults.standard.set(bedtime, forKey: Self.minuteKey)
        minute = bedtime
        on = true
        let content = UNMutableNotificationContent()
        content.title = "Bed in \(Self.lead) minutes"
        content.body = "You planned to be in bed by \(AlarmFace.clock(minutes: bedtime)). Time to put the phone down soon."
        content.sound = .default
        content.categoryIdentifier = "noctis.bedtime"       // carries the "Start sleep" button
        let at = (bedtime - Self.lead + 1440) % 1440
        try? await center.add(UNNotificationRequest(identifier: Self.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: at / 60, minute: at % 60), repeats: true)))
    }

    /// A new bedtime chosen while the reminder is off.
    func remember(_ bedtime: Int, pretend: Bool = false) {
        lastMinute = bedtime
        if !pretend { UserDefaults.standard.set(bedtime, forKey: Self.lastKey) }
    }

    /// Switches it off and forgets it: the notification that waits, and what was saved.
    func clear() async {
        turnOff()
        lastMinute = nil
        UserDefaults.standard.removeObject(forKey: Self.lastKey)
    }

    /// Switches it off, keeping the bedtime for next time.
    private func turnOff() {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [Self.id])
        UserDefaults.standard.removeObject(forKey: Self.key)
        UserDefaults.standard.removeObject(forKey: Self.minuteKey)
        on = false
        minute = nil
    }
}
