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
            if NoctisScene.shared.canBeSeen {
                NoctisScene.shared.showAlarmSet(time: parts.time, suffix: parts.suffix)
                UIAccessibility.post(notification: .announcement, argument: "Alarm set for \(parts.time) \(parts.suffix ?? "")")
            } else {
                moment = Moment(alarm: alarm)
            }
        }
    }

    /// "6:00 AM" as "6:00" and "AM"; 24-hour phones get just the time.
    static func parts(_ alarm: DeviceAlarm) -> (time: String, suffix: String?) {
        let text = AlarmFace.clock(minutes: alarm.hour * 60 + alarm.minute)
        // The phone writes a narrow space before AM and PM, not a plain one.
        let bits = text.split(maxSplits: 1, whereSeparator: { $0.isWhitespace }).map(String.init)
        guard bits.count == 2, bits[0].contains(where: { $0.isNumber }) else { return (text, nil) }
        return (bits[0], bits[1])
    }

    #if DEBUG
    /// `-NOCTIS_ALARMSET`: the demo shows the moment for a 6:00 weekday alarm on NOCTIS's screen and keeps it up, for pictures.
    static let demoHolds = ProcessInfo.processInfo.arguments.contains("-NOCTIS_ALARMSET")
    #endif

    func dismiss() { moment = nil }
}

struct AlarmSetOverlay: View {
    @State private var celebration = AlarmCelebration.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
                    .transition(reduceMotion ? AnyTransition.opacity
                                : AnyTransition.move(edge: .top).combined(with: .opacity).combined(with: .scale(scale: 0.94)))
            }
        }
        .animation(reduceMotion ? Pace.state : Pace.settle, value: celebration.moment)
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

/// The card: a lamp comes on, a tick is drawn across it, and as the tick lands the hand feels it and light spreads from it.
private struct AlarmSetCard: View {
    let moment: AlarmCelebration.Moment
    let close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noctisNow) private var adjustNow
    @State private var tick: CGFloat = 0
    @State private var lamp = false
    @State private var words = false
    @State private var rings = 0
    @State private var pull: CGFloat = 0

    private var parts: (time: String, suffix: String?) { AlarmCelebration.parts(moment.alarm) }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 30, style: .continuous) }

    private var when: String {
        let now = adjustNow(Date())
        let left = AlarmFace.caption(moment.alarm, now: now)
        let next = left.hasPrefix("in ") ? "Rings \(left)" : left
        return moment.alarm.days.isEmpty ? next : "\(next) · \(moment.alarm.daysText)"
    }

    var body: some View {
        HStack(spacing: 18) {
            badge
            text
            Spacer(minLength: 0)
        }
        .padding(.vertical, 18)
        .padding(.horizontal, 20)
        .background { back }
        .clipShape(shape)
        .overlay(shape.strokeBorder(CardRim.gradient, lineWidth: 0.75))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .offset(y: pull)
        .gesture(flick)
        .onTapGesture { close() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Alarm set for \(parts.time) \(parts.suffix ?? ""). \(when).")
        .accessibilityHint("Closes this card")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { close() }
        .task { await play() }
    }

    private var badge: some View {
        ZStack {
            Circle()
                .fill(RadialGradient(colors: [Color(hex: 0xFFE9CF), Brand.dawn, Brand.amber],
                                     center: UnitPoint(x: 0.38, y: 0.3), startRadius: 2, endRadius: 44))
                .shadow(color: Brand.amber.opacity(lamp ? 0.6 : 0), radius: 18)
                .scaleEffect(lamp || reduceMotion ? 1 : 0.2)
                .opacity(lamp ? 1 : 0)
            DrawnTick(drawn: tick)
                .stroke(Brand.ink, style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
                .frame(width: 23, height: 17)
        }
        .frame(width: 54, height: 54)
        // Larger than the lamp, without taking room: the light runs out under the words.
        .background { LampRings(trigger: rings).frame(width: 260, height: 260) }
    }

    private var text: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Alarm set").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.dawn)
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                Text(parts.time).font(.sora(40, .light, relativeTo: .largeTitle)).monospacedDigit()
                if let suffix = parts.suffix { Text(suffix).font(.sora(16, .regular, relativeTo: .headline)) }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .foregroundStyle(.white)
            Text(when).font(.subheadline).foregroundStyle(Color.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .opacity(words ? 1 : 0)
        .offset(x: words || reduceMotion ? 0 : -10)
    }

    private var back: some View {
        ZStack {
            Rectangle().fill(.ultraThinMaterial)
            Color.black.opacity(0.45)
            RadialGradient(colors: [Brand.amber.opacity(lamp ? 0.26 : 0), .clear],
                           center: UnitPoint(x: 0.13, y: 0.5), startRadius: 0, endRadius: 210)
        }
    }

    /// Flicked up, it goes; let go too soon, it springs back.
    private var flick: some Gesture {
        DragGesture(minimumDistance: 6)
            .onChanged { value in pull = min(value.translation.height, 14) }
            .onEnded { value in
                if value.translation.height < -24 || value.predictedEndTranslation.height < -80 {
                    close()
                } else {
                    withAnimation(Pace.touch) { pull = 0 }
                }
            }
    }

    private func play() async {
        UIAccessibility.post(notification: .announcement, argument: "Alarm set for \(parts.time) \(parts.suffix ?? "")")
        if reduceMotion {
            tick = 1
            withAnimation(Pace.state) { lamp = true; words = true }
            Haptics.success()
        } else {
            withAnimation(Pace.settle) { lamp = true }
            withAnimation(Pace.page.delay(0.1)) { words = true }
            withAnimation(.easeOut(duration: 0.3).delay(0.2)) { tick = 1 }
            // The end of the long arm: felt and seen together.
            try? await Task.sleep(for: .milliseconds(440))
            guard !Task.isCancelled else { return }
            Haptics.success()
            rings += 1
        }
        try? await Task.sleep(for: .seconds(2.8))
        // A newer card may have taken this one's place: only this one closes itself.
        guard !Task.isCancelled else { return }
        close()
    }
}
