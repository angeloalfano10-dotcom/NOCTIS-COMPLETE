import Foundation
import UserNotifications

/// One notification, 30 minutes before the bedtime someone chose to try. It repeats every evening until it is switched off.
@MainActor @Observable
final class BedtimeReminder {
    static let shared = BedtimeReminder()
    private static let key = "noctis.bedtimeReminder", minuteKey = "noctis.bedtimeReminder.minute"
    private static let id = "noctis.bedtime"
    static let lead = 30

    private(set) var on: Bool
    /// False once the person said no to notifications in Settings.
    private(set) var allowed = true

    init() {
        // Only a reminder that was given a bedtime is still one.
        on = UserDefaults.standard.bool(forKey: Self.key) && UserDefaults.standard.object(forKey: Self.minuteKey) != nil
        #if DEBUG
        if Demo.scenario != nil { on = false }
        #endif
    }

    /// - Parameter bedtime: minutes after midnight.
    func set(_ wanted: Bool, bedtime: Int) async {
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        if wanted {
            #if DEBUG
            if Demo.scenario != nil { on = true; return }
            #endif
            allowed = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            on = allowed
        } else {
            on = false
        }
        UserDefaults.standard.set(on, forKey: Self.key)
        guard on else { return }
        UserDefaults.standard.set(bedtime, forKey: Self.minuteKey)
        let content = UNMutableNotificationContent()
        content.title = "Bed in \(Self.lead) minutes"
        content.body = "In bed by \(AlarmFace.clock(minutes: bedtime)) is when you sleep longest. Time to put the phone down soon."
        content.sound = .default
        let at = (bedtime - Self.lead + 1440) % 1440
        try? await center.add(UNNotificationRequest(identifier: Self.id, content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: at / 60, minute: at % 60), repeats: true)))
    }
}
