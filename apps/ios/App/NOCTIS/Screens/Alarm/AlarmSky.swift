import SwiftUI
import NoctisCore

/// The sky at an alarm's time, and the words and numbers alarms are written with.
enum AlarmFace {
    /// The alarm's time as NOCTIS shows it, whatever zone the phone is in.
    static func date(hour: Int, minute: Int, on day: Date = Date()) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    /// "6:45 AM", or "06:45". Minutes may run below zero: that is the evening before.
    static func clock(minutes: Int) -> String {
        let m = (minutes % 1440 + 1440) % 1440
        return date(hour: m / 60, minute: m % 60).formatted(date: .omitted, time: .shortened)
    }

    /// "Weekdays", "Mon, Wed", "Once" or "Tomorrow".
    static func days(_ alarm: DeviceAlarm, now: Date) -> String {
        guard alarm.days.isEmpty, let date = alarm.date, date.count == 8 else { return alarm.daysText }
        return DeviceAlarm.friendlyDateKey(date, now: now)
    }

    /// How long until it rings: "in 8 h 20 min", or the day when it is further away.
    static func caption(_ alarm: DeviceAlarm, now: Date) -> String {
        guard alarm.on else { return "Switched off" }
        guard let at = alarm.next(after: now) else {
            return alarm.omit != nil && alarm.omit == alarm.date ? "Skipped" : "This time has passed"
        }
        let left = at.timeIntervalSince(now)
        if left < 86_400 { return "in \(sleepDuration(max(60, left)))" }
        let calendar = alarm.resolvedCalendar()
        let days = calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: calendar.startOfDay(for: at)).day ?? 1
        let day = DeviceAlarm.friendlyDateKey(DeviceAlarm.dateKey(for: at, calendar: calendar), now: now, calendar: calendar)
        return days <= 1 ? day : "\(day), in \(days) days"
    }

    /// The colours of a clear sky at that time of day.
    @MainActor
    static func sky(hour: Int, minute: Int, now: Date, stage: StageState?) -> [Color] {
        Sky.look(at: date(hour: hour, minute: minute, on: now), weather: nil, lat: stage?.place?.lat, lon: stage?.place?.lon)
            .gradient.map(\.color)
    }
}

/// The page behind the editor: the night, with a breath of the sky at the chosen time at its top.
struct AlarmSkyWash: View {
    let hour: Int
    let minute: Int
    @Environment(StageState.self) private var stage: StageState?
    @Environment(\.noctisNow) private var adjustNow

    var body: some View {
        // A step every quarter of an hour is plenty: the fade between them hides it.
        let quarter = minute / 15 * 15
        ZStack(alignment: .top) {
            Ink.page
            LinearGradient(colors: AlarmFace.sky(hour: hour, minute: quarter, now: adjustNow(Date()), stage: stage),
                           startPoint: .top, endPoint: .bottom)
                .frame(height: 560)
                .mask(LinearGradient(colors: [.black, .black, .clear], startPoint: .top, endPoint: .bottom))
                .opacity(0.32)
                .animation(.smooth(duration: 0.5), value: hour * 60 + quarter)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
