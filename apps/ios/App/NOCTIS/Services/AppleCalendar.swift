import EventKit
import NoctisCore

/// Apple Calendar on this iPhone, read with EventKit. Every calendar the owner has on the phone (iCloud, Exchange, a
/// subscribed one) is read; nothing is ever written. iOS 17 asks for "full access", the only kind that can read events.
@MainActor
final class EventKitCalendar: DeviceCalendar {
    private let store = EKEventStore()

    var access: CalendarAccess {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: return .allowed
        case .notDetermined: return .notAsked
        default: return .denied            // denied, restricted, or write-only
        }
    }

    func requestAccess() async -> Bool {
        do { return try await store.requestFullAccessToEvents() } catch { return false }
    }

    func events(days: Int) async -> [DeviceEvent] {
        guard access == .allowed else { return [] }
        let calendar = Calendar.current
        let from = calendar.startOfDay(for: Date())
        guard let to = calendar.date(byAdding: .day, value: max(1, days), to: from) else { return [] }
        let predicate = store.predicateForEvents(withStart: from, end: to, calendars: nil)
        let now = Date()
        return store.events(matching: predicate)
            .filter { $0.isAllDay || $0.endDate > now }               // what is over has gone from "what's next"
            .sorted { $0.startDate < $1.startDate }
            .map { DeviceEvent(title: $0.title ?? "", start: $0.startDate, allDay: $0.isAllDay) }
    }
}
