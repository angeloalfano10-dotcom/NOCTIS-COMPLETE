import SwiftUI
import NoctisCore

/// How long the owner wants to be in bed each night: the streak's target. Kept on this phone.
@MainActor @Observable
final class SleepGoal {
    static let shared = SleepGoal()
    private static let key = "noctis.sleepGoalMinutes"

    private(set) var seconds: TimeInterval

    init() {
        let saved = UserDefaults.standard.integer(forKey: Self.key)
        seconds = saved > 0 ? TimeInterval(saved * 60) : SleepStreak.defaultGoal
        #if DEBUG
        // The sample week is about seven hours a night: a 7-hour goal gives the pictures a streak to show.
        if Demo.scenario != nil { seconds = 7 * 3600 }
        #endif
    }

    func set(_ value: TimeInterval) {
        let clamped = min(max(value, SleepStreak.goalRange.lowerBound), SleepStreak.goalRange.upperBound)
        seconds = clamped
        UserDefaults.standard.set(Int(clamped / 60), forKey: Self.key)
    }

    /// Half-hour steps from 5 to 11 hours.
    static let choices: [TimeInterval] = stride(from: 5.0 * 3600, through: 11.0 * 3600, by: 1800).map { $0 }
}

extension SleepSession {
    func streak(now: Date) -> SleepStreak {
        SleepStreak.build(nights: book.nights, goal: SleepGoal.shared.seconds, today: now)
    }
}

/// The flame: burning while there is a streak, an outline when there isn't one yet. It moves only while someone can see it, and
/// stands still with Reduce Motion.
struct StreakFlame: View {
    let count: Int
    var size: CGFloat = 44
    var bump = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.activePage) private var active
    @Environment(\.scenePhase) private var phase
    @State private var seen = false
    @State private var pop: CGFloat = 1

    private var burning: Bool {
        #if DEBUG
        // Still pictures: the screenshot tests wait for the app to settle.
        if Demo.scenario != nil && !Demo.live { return false }
        #endif
        return count > 0 && seen && active && phase == .active && !reduceMotion
    }

    var body: some View {
        ZStack {
            if count > 0 {
                TimelineView(.animation(minimumInterval: 1.0 / 24, paused: !burning)) { time in
                    Canvas { g, box in
                        Flame.draw(g, box, at: burning ? time.date.timeIntervalSinceReferenceDate : 0.4)
                    }
                }
            } else {
                Image(systemName: "flame")
                    .font(.system(size: size, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.75))
            }
        }
        .frame(width: size * 1.2, height: size * 1.2)
        .scaleEffect(pop, anchor: .bottom)
        .onSeen { seen = $0 }
        .onChange(of: bump) { _, _ in
            guard !reduceMotion else { return }
            withAnimation(Pace.instant) { pop = 1.28 }
            withAnimation(Pace.settle.delay(0.13)) { pop = 1 }
        }
        .accessibilityHidden(true)
    }
}

/// Draws one moment of a flame: a sway at the tip, a lick that comes and goes, and a paler heart that lags behind.
private enum Flame {
    static func draw(_ g: GraphicsContext, _ size: CGSize, at t: Double) {
        let whole = CGRect(x: size.width * 0.12, y: size.height * 0.04, width: size.width * 0.76, height: size.height * 0.9)
        let middle = CGPoint(x: size.width / 2, y: size.height * 0.62)
        let reach = size.width * 0.5
        g.fill(Path(ellipseIn: CGRect(origin: .zero, size: size)),
               with: .radialGradient(Gradient(colors: [Brand.amber.opacity(0.38), .clear]), center: middle, startRadius: 0, endRadius: reach))
        g.fill(shape(in: whole, at: t), with: .linearGradient(
            Gradient(colors: [Color(hex: 0xFF7A3D), Brand.amber, Color(hex: 0xFFC98C)]),
            startPoint: CGPoint(x: 0, y: whole.minY), endPoint: CGPoint(x: 0, y: whole.maxY)))
        let heart = CGRect(x: whole.midX - whole.width * 0.27, y: whole.maxY - whole.height * 0.56,
                           width: whole.width * 0.54, height: whole.height * 0.54)
        g.fill(shape(in: heart, at: t - 0.35), with: .linearGradient(
            Gradient(colors: [Color(hex: 0xFFD9A0), Color(hex: 0xFFF6E3)]),
            startPoint: CGPoint(x: 0, y: heart.minY), endPoint: CGPoint(x: 0, y: heart.maxY)))
    }

    private static func shape(in r: CGRect, at t: Double) -> Path {
        let sway = CGFloat(0.055 * sin(t * 2.6) + 0.03 * sin(t * 4.3 + 1))
        let lick = CGFloat(0.045 * sin(t * 5.1))
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: r.minX + r.width * x, y: r.minY + r.height * y) }
        let tip = at(0.54 + sway, 0.04 + lick)
        var p = Path()
        p.move(to: tip)
        p.addCurve(to: at(0.96, 0.66), control1: at(0.60 + sway * 0.6, 0.24), control2: at(0.94, 0.42))
        p.addCurve(to: at(0.5, 1), control1: at(0.97, 0.88), control2: at(0.74, 1))
        p.addCurve(to: at(0.04, 0.66), control1: at(0.26, 1), control2: at(0.03, 0.88))
        p.addCurve(to: at(0.30 + sway * 0.4, 0.34 - lick), control1: at(0.05, 0.52), control2: at(0.20, 0.46))
        p.addCurve(to: tip, control1: at(0.42 + sway * 0.6, 0.28), control2: at(0.50 + sway, 0.18))
        p.closeSubpath()
        return p
    }
}

/// The streak and the week as one piece: the flame and the count, a bar a day against the goal with that day's mark under it,
/// and the goal itself. Touch a day to read it.
struct StreakWeekCard: View {
    let streak: SleepStreak
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var bump = 0
    @State private var shown = false
    @State private var picked: Int?
    @State private var letGo: Task<Void, Never>?

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 20) {
                count
                week
                Text(line)
                    .noctis(.small, .custom(picked == nil ? CoachInk.soft : .white))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                    .accessibilityHidden(picked != nil)
                footer
            }
        }
        .whenFirstSeen {
            if reduceMotion { shown = true } else { withAnimation(Pace.settle) { shown = true } }
            if streak.grewToday { bump += 1 }
        }
        .onDisappear { letGo?.cancel() }
    }

    // MARK: The count

    private var count: some View {
        HStack(alignment: .center, spacing: 14) {
            StreakFlame(count: streak.current, size: 48, bump: bump)
            VStack(alignment: .leading, spacing: 2) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    RollingNumber(value: Double(streak.current)) { "\(Int($0.rounded()))" }
                        .font(.sora(50, .light, relativeTo: .largeTitle))
                        .foregroundStyle(.white)
                    Text("night streak").noctis(.headline, .custom(Brand.dawn))
                }
                Text(streak.current == 0 ? streak.headline : streak.nudge)
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(streak.headline). \(streak.nudge)")
    }

    // MARK: The week

    private var tracked: [TimeInterval] { streak.week.compactMap(\.inBed) }

    private var week: some View {
        let top = max(streak.goal * 1.25, (tracked.max() ?? 0) * 1.05)
        let tall: CGFloat = 104
        return VStack(spacing: 10) {
            ZStack(alignment: .topLeading) {
                HStack(alignment: .bottom, spacing: 0) {
                    ForEach(Array(streak.week.enumerated()), id: \.element.id) { i, day in
                        WeekBar(day: day, share: (day.inBed ?? 0) / top, tall: tall, shown: shown,
                                dimmed: picked != nil && picked != i)
                            .animation(reduceMotion ? nil : Pace.settle.delay(picked == nil ? 0.07 * Double(i) : 0), value: shown)
                    }
                }
                goalLine(at: tall * CGFloat(1 - streak.goal / top))
            }
            .frame(height: tall)
            HStack(spacing: 0) {
                ForEach(Array(streak.week.enumerated()), id: \.element.id) { i, day in
                    WeekMark(day: day, goal: streak.goal, shown: shown, picked: picked == i)
                        .animation(reduceMotion ? nil : Pace.touch.delay(0.35 + 0.09 * Double(i)), value: shown)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(words(day))
                }
            }
        }
        .overlay {
            ScrubPad(onMove: { pick($0.column(of: streak.week.count)) },
                     onEnd: { _ in release() },
                     onTap: { spot in
                         pick(spot.column(of: streak.week.count))
                         release()
                     },
                     onCancel: { release() })
                .accessibilityHidden(true)
        }
    }

    private func goalLine(at y: CGFloat) -> some View {
        GoalDash()
            .trim(from: 0, to: shown ? 1 : 0)
            .stroke(Brand.dawn.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
            .frame(height: 1)
            .overlay(alignment: .bottomTrailing) {
                Text("Goal \(streak.goalText)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Brand.dawn)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Brand.night.opacity(0.8), in: Capsule())
                    .fixedSize()
                    .offset(y: -4)
            }
            .offset(y: y)
            .accessibilityHidden(true)
    }

    private func pick(_ i: Int) {
        letGo?.cancel()
        guard i != picked else { return }
        Haptics.tick()
        withAnimation(Pace.state) { picked = i }
    }

    private func release() {
        letGo?.cancel()
        letGo = Task {
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(Pace.page) { picked = nil }
        }
    }

    // MARK: Words

    /// The week in a sentence, or the day under the finger.
    private var line: String {
        if let picked, streak.week.indices.contains(picked) { return words(streak.week[picked]) + "." }
        guard !tracked.isEmpty else { return "No nights this week yet. Start sleep tonight and the bars fill in." }
        let average = tracked.reduce(0, +) / Double(tracked.count)
        let nights = tracked.count == 1 ? "1 night" : "\(tracked.count) nights"
        let hits = streak.week.filter { $0.mark == .hit }.count
        return "You averaged \(sleepDuration(average)) in bed over \(nights). \(hits) of them reached your \(streak.goalText) goal."
    }

    private func words(_ day: SleepStreak.Day) -> String {
        let name = day.date.formatted(.dateTime.weekday(.wide))
        switch day.mark {
        case .hit: return "\(name), \(sleepDuration(day.inBed ?? 0)) in bed, goal reached"
        case .short: return "\(name), \(sleepDuration(day.inBed ?? 0)) in bed, under the goal"
        case .today: return "\(name), tonight still to come"
        case .none: return "\(name), no night tracked"
        }
    }

    // MARK: The goal

    private var footer: some View {
        HStack {
            GoalMenu { bump += 1 }
            Spacer()
            if streak.best > 0 {
                Text("Best \(streak.best)")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(CoachInk.soft)
            }
        }
    }
}

/// How long to be in bed each night, and the way to change it.
struct GoalMenu: View {
    var changed: () -> Void = {}
    @State private var goal = SleepGoal.shared

    var body: some View {
        Menu {
            ForEach(SleepGoal.choices, id: \.self) { value in
                Button {
                    Haptics.selection()
                    withAnimation(Pace.settle) { goal.set(value) }
                    changed()
                } label: {
                    if value == goal.seconds { Label(sleepDuration(value), systemImage: "checkmark") }
                    else { Text(sleepDuration(value)) }
                }
            }
        } label: {
            Label("Goal \(sleepDuration(goal.seconds)) in bed", systemImage: "target")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.dawn)
                .frame(minHeight: 44)
        }
        .accessibilityHint("Changes how long you want to be in bed each night")
    }
}

private struct GoalDash: Shape {
    func path(in rect: CGRect) -> Path {
        Path { p in
            p.move(to: CGPoint(x: rect.minX, y: rect.midY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.midY))
        }
    }
}

/// One day's time in bed, growing up from the ground.
private struct WeekBar: View {
    let day: SleepStreak.Day
    let share: Double
    let tall: CGFloat
    let shown: Bool
    let dimmed: Bool

    private var fill: AnyShapeStyle {
        day.mark == .hit
            ? AnyShapeStyle(LinearGradient(colors: [Brand.dawn, Brand.amber], startPoint: .top, endPoint: .bottom))
            : AnyShapeStyle(Brand.amber.opacity(0.45))
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Capsule().fill(Color.white.opacity(0.05))
            if day.inBed != nil {
                Capsule().fill(fill).frame(height: max(12, tall * CGFloat(shown ? share : 0)))
            }
        }
        .frame(width: 14, height: tall)
        .opacity(dimmed ? 0.35 : 1)
        .frame(maxWidth: .infinity)
        .accessibilityHidden(true)
    }
}

/// That day's mark: a lit flame for a night that hit the goal, a ring filled as far as a short one got, a dot for no night,
/// and a dashed ring for today while it's still to play for.
private struct WeekMark: View {
    let day: SleepStreak.Day
    let goal: TimeInterval
    let shown: Bool
    let picked: Bool

    var body: some View {
        VStack(spacing: 6) {
            mark
                .frame(width: 26, height: 26)
                .scaleEffect(shown ? 1 : 0.3)
                .opacity(shown ? 1 : 0)
            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                .font(.caption.weight(.semibold))
                .foregroundStyle(picked || day.mark == .today ? .white : CoachInk.soft)
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var mark: some View {
        switch day.mark {
        case .hit:
            Circle().fill(LinearGradient(colors: [Brand.dawn, Brand.amber], startPoint: .top, endPoint: .bottom))
                .overlay { Image(systemName: "flame.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(Brand.ink) }
        case .short:
            Circle().stroke(Brand.amber.opacity(0.35), lineWidth: 3).padding(1.5)
                .overlay {
                    Circle().trim(from: 0, to: CGFloat(shown ? min(0.98, (day.inBed ?? 0) / max(goal, 1)) : 0))
                        .stroke(Brand.amber, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                        .padding(1.5)
                }
        case .today:
            Circle().strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
        case .none:
            Circle().fill(Color.white.opacity(0.12)).padding(8)
        }
    }
}

/// The morning's streak moment: the old number rolls to the new one as the flame catches.
struct StreakMorning: View {
    let streak: SleepStreak
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Int
    @State private var bump = 0

    init(streak: SleepStreak) {
        self.streak = streak
        _shown = State(initialValue: streak.grewToday ? max(0, streak.current - 1) : streak.current)
    }

    var body: some View {
        HStack(spacing: 14) {
            StreakFlame(count: shown, size: 38, bump: bump)
                .background { LampRings(trigger: bump, color: Brand.amber).frame(width: 96, height: 96) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .noctis(.headline, .night)
                    .contentTransition(.numericText())
                Text(detail)
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .combine)
        .task {
            guard streak.grewToday, shown != streak.current else { return }
            try? await Task.sleep(for: .milliseconds(reduceMotion ? 0 : 700))
            withAnimation(.spring(duration: 0.5, bounce: 0.4)) { shown = streak.current }
            bump += 1
            Haptics.success()
        }
    }

    private var title: String {
        if streak.grewToday { return shown == 1 ? "Streak started: 1 night" : "Streak: \(shown) nights" }
        return streak.current > 0 ? "Streak: \(streak.current) nights" : "No streak this morning"
    }

    private var detail: String {
        if streak.grewToday {
            return streak.current >= streak.best && streak.current > 1 ? "Your best yet. Keep it going tonight." : "You hit your \(streak.goalText) goal. Same again tonight."
        }
        return "A bit short of your \(streak.goalText) goal. Tonight starts a new one."
    }
}
