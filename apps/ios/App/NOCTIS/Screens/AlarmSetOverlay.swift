import SwiftUI
import NoctisCore

/// The moment an alarm is saved on NOCTIS. NOCTIS shows it on its own screen: the eyes close, the time appears, a tick is
/// drawn under it with a buzz, and NOCTIS hops. When NOCTIS isn't on screen (a page without it), a small card says the same.
@MainActor @Observable
final class AlarmCelebration {
    static let shared = AlarmCelebration()
    struct Moment: Equatable, Identifiable {
        let id = UUID()
        let alarm: DeviceAlarm
    }
    /// The fallback card, when NOCTIS can't be seen.
    private(set) var moment: Moment?

    /// After the editor has slid away.
    func show(_ alarm: DeviceAlarm) {
        guard alarm.on else { return }
        Task {
            try? await Task.sleep(for: .milliseconds(420))
            let parts = Self.parts(alarm)
            if NoctisScene.shared.viewsShowing > 0 {
                NoctisScene.shared.showAlarmSet(time: parts.time, suffix: parts.suffix)
                UIAccessibility.post(notification: .announcement, argument: "Alarm set for \(parts.time) \(parts.suffix ?? "")")
            } else {
                moment = Moment(alarm: alarm)
            }
        }
    }

    /// "6:00 AM" as "6:00" and "AM"; 24-hour phones get just the time.
    static func parts(_ alarm: DeviceAlarm) -> (time: String, suffix: String?) {
        let cal = alarm.resolvedCalendar()
        let date = cal.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: Date()) ?? Date()
        let text = date.formatted(date: .omitted, time: .shortened)
        let bits = text.split(separator: " ", maxSplits: 1).map(String.init)
        return bits.count == 2 ? (bits[0], bits[1]) : (text, nil)
    }

    #if DEBUG
    /// `-NOCTIS_ALARMSET`: the demo shows the moment for a 6:00 weekday alarm on NOCTIS's screen and keeps it up, for pictures.
    static let demoHolds = ProcessInfo.processInfo.arguments.contains("-NOCTIS_ALARMSET")
    #endif

    func dismiss() { moment = nil }
}

struct AlarmSetOverlay: View {
    @State private var celebration = AlarmCelebration.shared
    #if DEBUG
    @State private var demoShown = false
    #endif

    var body: some View {
        ZStack(alignment: .top) {
            // Something to hang the demo's task on, and never in the way of a touch.
            Color.clear.allowsHitTesting(false)
            if let moment = celebration.moment {
                AlarmSetCard(moment: moment) { celebration.dismiss() }
                    .id(moment.id)
                    .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.spring(duration: 0.4, bounce: 0.2), value: celebration.moment)
        #if DEBUG
        .task {
            guard AlarmCelebration.demoHolds, !demoShown else { return }
            demoShown = true
            try? await Task.sleep(for: .seconds(1))
            let parts = AlarmCelebration.parts(DeviceAlarm(id: "demo", hour: 6, minute: 0, days: [1, 2, 3, 4, 5], window: 30, on: true))
            NoctisScene.shared.showAlarmSet(time: parts.time, suffix: parts.suffix, hold: true)
        }
        #endif
    }
}

private struct AlarmSetCard: View {
    let moment: AlarmCelebration.Moment
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noctisNow) private var adjustNow
    @State private var tick: CGFloat = 0
    @State private var badge = false

    private var parts: (time: String, suffix: String?) { AlarmCelebration.parts(moment.alarm) }

    private var at: Date? { moment.alarm.next(after: adjustNow(Date()), calendar: moment.alarm.resolvedCalendar()) }
    private var left: TimeInterval { (at ?? Date()).timeIntervalSince(adjustNow(Date())) }

    private var when: String {
        guard at != nil else { return moment.alarm.daysText }
        let days = moment.alarm.days.isEmpty ? "" : " · \(moment.alarm.daysText)"
        return "Rings in \(sleepDuration(max(60, left)))\(days)"
    }

    var body: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle().fill(Brand.dawn).frame(width: 40, height: 40)
                    .scaleEffect(badge ? 1 : 0.3).opacity(badge ? 1 : 0)
                TickShape()
                    .trim(from: 0, to: tick)
                    .stroke(Brand.ink, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
                    .frame(width: 18, height: 14)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("Alarm set · \(parts.time)\(parts.suffix.map { " " + $0 } ?? "")")
                    .font(.headline).foregroundStyle(.white)
                Text(when).font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .background(Color.black.opacity(0.4), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .onTapGesture { close() }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Alarm set for \(parts.time) \(parts.suffix ?? ""). \(when).")
        .task {
            if reduceMotion {
                badge = true; tick = 1
                Haptics.success()
            } else {
                withAnimation(.spring(duration: 0.45, bounce: 0.45)) { badge = true }
                withAnimation(.easeOut(duration: 0.32).delay(0.12)) { tick = 1 }
                try? await Task.sleep(for: .milliseconds(420))
                Haptics.success()
            }
            try? await Task.sleep(for: .seconds(2.6))
            close()
        }
    }
}

/// A tick, drawn from its short arm to the end of the long one.
private struct TickShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.midY + r.height * 0.05))
        p.addLine(to: CGPoint(x: r.minX + r.width * 0.36, y: r.maxY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        return p
    }
}
