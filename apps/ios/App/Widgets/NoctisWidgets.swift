import SwiftUI
import WidgetKit
import NoctisCore

@main
struct NoctisWidgetsBundle: WidgetBundle {
    var body: some Widget {
        NoctisNextAlarmWidget()
    }
}

struct NextAlarmEntry: TimelineEntry {
    let date: Date
    let snapshot: NextAlarmSnapshot
}

struct NextAlarmProvider: TimelineProvider {
    func placeholder(in context: Context) -> NextAlarmEntry {
        NextAlarmEntry(date: Date(), snapshot: WidgetSampleSnapshots.scheduledOnline)
    }

    func getSnapshot(in context: Context, completion: @escaping (NextAlarmEntry) -> Void) {
        if context.isPreview {
            completion(NextAlarmEntry(date: Date(), snapshot: WidgetSampleSnapshots.scheduledOnline))
        } else {
            completion(NextAlarmEntry(date: Date(), snapshot: loadSnapshot()))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<NextAlarmEntry>) -> Void) {
        let now = Date()
        let snapshot = loadSnapshot()
        let entry = NextAlarmEntry(date: now, snapshot: snapshot)
        let refreshAt = min(
            now.addingTimeInterval(15 * 60),
            snapshot.confirmedAt?.addingTimeInterval(NextAlarmSnapshot.defaultStaleInterval) ?? now.addingTimeInterval(15 * 60)
        )
        completion(Timeline(entries: [entry], policy: .after(max(now.addingTimeInterval(60), refreshAt))))
    }

    private func loadSnapshot() -> NextAlarmSnapshot {
        let data = UserDefaults(suiteName: NextAlarmSnapshot.appGroup)?.data(forKey: NextAlarmSnapshot.storageKey)
        return NextAlarmSnapshot.decode(data)
    }
}

struct NoctisNextAlarmWidget: Widget {
    let kind = "NoctisNextAlarmWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NextAlarmProvider()) { entry in
            NextAlarmWidgetView(entry: entry)
        }
        .configurationDisplayName("Next Wake Alarm")
        .description("Shows your last confirmed NOCTIS wake alarm and confirmation timestamp.")
        .supportedFamilies([.accessoryInline, .accessoryRectangular, .systemSmall, .systemMedium])
    }
}

struct NextAlarmWidgetView: View {
    let entry: NextAlarmEntry
    @Environment(\.widgetFamily) private var family

    private var state: WidgetAlarmDisplayState {
        entry.snapshot.displayState(at: entry.date)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryInline:
                inlineView
            case .accessoryRectangular:
                rectangularView
            default:
                homeWidgetView
            }
        }
        .containerBackground(for: .widget) {
            Color(red: 0x0B / 255.0, green: 0x0A / 255.0, blue: 0x0C / 255.0)
        }
    }

    @ViewBuilder private var inlineView: some View {
        switch state {
        case .unlinked:
            Text("NOCTIS not linked")
        case .noAlarm(_, let offline, let stale):
            Text(offline ? "No alarm (Offline)" : (stale ? "No alarm (Stale)" : "No NOCTIS alarm"))
        case .scheduled(_, let localTime, _, _, _, _, let offline, let stale):
            let suffix = offline ? " · Offline" : (stale ? " · Stale" : "")
            Text("Wake \(localTime)\(suffix)")
        }
    }

    @ViewBuilder private var rectangularView: some View {
        switch state {
        case .unlinked:
            VStack(alignment: .leading, spacing: 2) {
                Text("NOCTIS").font(.caption.weight(.semibold))
                Text("Open app to link device").font(.caption2)
            }
        case .noAlarm(let confirmedAt, let offline, let stale):
            VStack(alignment: .leading, spacing: 2) {
                Text("No alarm scheduled").font(.caption.weight(.semibold))
                Text(statusNote(confirmedAt: confirmedAt, offline: offline, stale: stale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        case .scheduled(_, let localTime, let boardTime, let dateText, let tzChanged, let confirmedAt, let offline, let stale):
            VStack(alignment: .leading, spacing: 2) {
                Text("\(localTime) · \(dateText)").font(.headline.monospacedDigit())
                if tzChanged, let boardTime {
                    Text("Device \(boardTime)").font(.caption2)
                }
                Text(statusNote(confirmedAt: confirmedAt, offline: offline, stale: stale))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var homeWidgetView: some View {
        let nightInk = Color.white
        let secondaryInk = Color.white.opacity(0.72)
        let accentInk = Color(red: 0x6F / 255.0, green: 0x8C / 255.0, blue: 0xFF / 255.0)
        let amberInk = Color(red: 0xFF / 255.0, green: 0xB3 / 255.0, blue: 0x6B / 255.0)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.snapshot.boardName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(secondaryInk)
                Spacer()
                if case .scheduled(_, _, _, _, _, _, let offline, let stale) = state, offline || stale {
                    Text(offline ? "Offline" : "Cached")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(amberInk)
                } else if case .noAlarm(_, let offline, let stale) = state, offline || stale {
                    Text(offline ? "Offline" : "Cached")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(amberInk)
                } else {
                    Circle().fill(accentInk).frame(width: 7, height: 7)
                }
            }

            Spacer(minLength: 4)

            switch state {
            case .unlinked:
                Text("Not linked")
                    .font(.headline)
                    .foregroundStyle(nightInk)
                Text("Open NOCTIS to link your device.")
                    .font(.caption)
                    .foregroundStyle(secondaryInk)

            case .noAlarm(let confirmedAt, let offline, let stale):
                Text("No alarm set")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(nightInk)
                Text(statusNote(confirmedAt: confirmedAt, offline: offline, stale: stale))
                    .font(.caption2)
                    .foregroundStyle(secondaryInk)

            case .scheduled(_, let localTime, let boardTime, let dateText, let tzChanged, let confirmedAt, let offline, let stale):
                Text(localTime)
                    .font(.system(size: 32, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(nightInk)
                Text(dateText)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(nightInk)
                if tzChanged, let boardTime {
                    Text("Device clock \(boardTime)")
                        .font(.caption2)
                        .foregroundStyle(amberInk)
                }
                Text(statusNote(confirmedAt: confirmedAt, offline: offline, stale: stale))
                    .font(.caption2)
                    .foregroundStyle(secondaryInk)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .padding(14)
    }

    private func statusNote(confirmedAt: Date?, offline: Bool, stale: Bool) -> String {
        guard let confirmedAt else { return offline ? "Offline · Unconfirmed" : "Unconfirmed" }
        let at = confirmedAt.formatted(date: .omitted, time: .shortened)
        if offline { return "Offline · Last confirmed \(at)" }
        if stale { return "Stale cache · Confirmed \(at)" }
        return "Confirmed \(at)"
    }
}

/// Preview fixtures required for Task #16 (`no alarm`, `stale`, `offline`, and `time-zone change`).
enum WidgetSampleSnapshots {
    static let now = Date(timeIntervalSince1970: 1_760_040_000)

    static let scheduledOnline = NextAlarmSnapshot(
        linked: true,
        boardName: "NOCTIS",
        nextRingAt: now.addingTimeInterval(8 * 3600),
        alarmHour: 7,
        alarmMinute: 0,
        alarmTimeZoneID: TimeZone.current.identifier,
        windowMinutes: 30,
        confirmedAt: now.addingTimeInterval(-300),
        offlineAtLastCheck: false
    )

    static let noAlarm = NextAlarmSnapshot(
        linked: true,
        boardName: "NOCTIS",
        nextRingAt: nil,
        confirmedAt: now.addingTimeInterval(-240),
        offlineAtLastCheck: false
    )

    static let stale = NextAlarmSnapshot(
        linked: true,
        boardName: "NOCTIS",
        nextRingAt: now.addingTimeInterval(6 * 3600),
        alarmHour: 7,
        alarmMinute: 0,
        alarmTimeZoneID: TimeZone.current.identifier,
        windowMinutes: 20,
        confirmedAt: now.addingTimeInterval(-4 * 3600),
        offlineAtLastCheck: false
    )

    static let offline = NextAlarmSnapshot(
        linked: true,
        boardName: "NOCTIS",
        nextRingAt: now.addingTimeInterval(6 * 3600),
        alarmHour: 7,
        alarmMinute: 0,
        alarmTimeZoneID: TimeZone.current.identifier,
        windowMinutes: 20,
        confirmedAt: now.addingTimeInterval(-900),
        offlineAtLastCheck: true
    )

    static let timeZoneChanged = NextAlarmSnapshot(
        linked: true,
        boardName: "NOCTIS",
        nextRingAt: now.addingTimeInterval(8 * 3600),
        alarmHour: 7,
        alarmMinute: 0,
        alarmTimeZoneID: "Asia/Tokyo",
        windowMinutes: 30,
        confirmedAt: now.addingTimeInterval(-300),
        offlineAtLastCheck: false
    )
}

struct NoctisWidgets_Previews: PreviewProvider {
    static var previews: some View {
        Group {
            NextAlarmWidgetView(entry: NextAlarmEntry(date: WidgetSampleSnapshots.now, snapshot: WidgetSampleSnapshots.noAlarm))
                .previewContext(WidgetPreviewContext(family: .systemSmall))
                .previewDisplayName("No Alarm")

            NextAlarmWidgetView(entry: NextAlarmEntry(date: WidgetSampleSnapshots.now, snapshot: WidgetSampleSnapshots.stale))
                .previewContext(WidgetPreviewContext(family: .systemSmall))
                .previewDisplayName("Stale Cache")

            NextAlarmWidgetView(entry: NextAlarmEntry(date: WidgetSampleSnapshots.now, snapshot: WidgetSampleSnapshots.offline))
                .previewContext(WidgetPreviewContext(family: .systemSmall))
                .previewDisplayName("Offline")

            NextAlarmWidgetView(entry: NextAlarmEntry(date: WidgetSampleSnapshots.now, snapshot: WidgetSampleSnapshots.timeZoneChanged))
                .previewContext(WidgetPreviewContext(family: .systemMedium))
                .previewDisplayName("Time-Zone Change")
        }
    }
}
