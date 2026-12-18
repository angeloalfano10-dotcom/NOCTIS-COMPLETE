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

/// The flame: lit and warm while there is a streak, an outline when there isn't one yet.
struct StreakFlame: View {
    let count: Int
    var size: CGFloat = 44
    var bump = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            if count > 0 {
                Image(systemName: "flame.fill")
                    .font(.system(size: size * 1.08, weight: .semibold))
                    .foregroundStyle(Brand.amber.opacity(0.5))
                    .blur(radius: size * 0.22)
            }
            Image(systemName: count > 0 ? "flame.fill" : "flame")
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(count > 0
                                 ? AnyShapeStyle(LinearGradient(colors: [Color(hex: 0xFFE7B8), Brand.amber, Color(hex: 0xFF7A3D)],
                                                                startPoint: .top, endPoint: .bottom))
                                 : AnyShapeStyle(Color.white.opacity(0.75)))
                .symbolEffect(.bounce, value: reduceMotion ? 0 : bump)
        }
        .frame(width: size * 1.2, height: size * 1.2)
        .accessibilityHidden(true)
    }
}

/// The top of the Sleep tab: the streak, this week as seven dots, and the goal it counts against.
struct StreakCard: View {
    let streak: SleepStreak
    @State private var goal = SleepGoal.shared
    @State private var bump = 0

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 14) {
                    StreakFlame(count: streak.current, size: 40, bump: bump)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text("\(streak.current)")
                                .font(.sora(44, .light, relativeTo: .largeTitle))
                                .monospacedDigit()
                                .foregroundStyle(.white)
                                .contentTransition(.numericText())
                            Text("night streak")
                                .noctis(.headline, .custom(Brand.dawn))
                        }
                        Text(streak.current == 0 ? streak.headline : streak.nudge)
                            .noctis(.small, .custom(CoachInk.soft))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("\(streak.headline). \(streak.nudge)")

                WeekDots(days: streak.week, goal: streak.goal)

                HStack {
                    Menu {
                        ForEach(SleepGoal.choices, id: \.self) { value in
                            Button {
                                Haptics.selection()
                                withAnimation(.spring(duration: 0.4)) { goal.set(value) }
                                bump += 1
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
                    Spacer()
                    if streak.best > 0 {
                        Text("Best \(streak.best)")
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(CoachInk.soft)
                    }
                }
            }
        }
        .onAppear { if streak.grewToday { bump += 1 } }
    }
}

/// Seven days, oldest on the left: a lit flame for a night that hit the goal, a hollow ring for a short one, a dot for no
/// night, and today's ring dashed while it's still to play for.
struct WeekDots: View {
    let days: [SleepStreak.Day]
    let goal: TimeInterval

    var body: some View {
        HStack(spacing: 0) {
            ForEach(days) { day in
                VStack(spacing: 6) {
                    ZStack {
                        switch day.mark {
                        case .hit:
                            Circle().fill(LinearGradient(colors: [Brand.dawn, Brand.amber], startPoint: .top, endPoint: .bottom))
                            Image(systemName: "flame.fill").font(.system(size: 14, weight: .bold)).foregroundStyle(Brand.ink)
                        case .short:
                            Circle().strokeBorder(Brand.amber.opacity(0.7), lineWidth: 2)
                            if let t = day.inBed {
                                Circle().trim(from: 0, to: min(0.98, t / goal))
                                    .stroke(Brand.amber, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                                    .rotationEffect(.degrees(-90))
                                    .padding(2)
                            }
                        case .today:
                            Circle().strokeBorder(Color.white.opacity(0.7), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                        case .none:
                            Circle().fill(Color.white.opacity(0.1))
                        }
                    }
                    .frame(width: 32, height: 32)
                    Text(day.date.formatted(.dateTime.weekday(.narrow)))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(day.mark == .today ? .white : CoachInk.soft)
                }
                .frame(maxWidth: .infinity)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(label(day))
            }
        }
    }

    private func label(_ day: SleepStreak.Day) -> String {
        let name = day.date.formatted(.dateTime.weekday(.wide))
        switch day.mark {
        case .hit: return "\(name), goal reached"
        case .short: return "\(name), \(sleepDuration(day.inBed ?? 0)) in bed, under the goal"
        case .today: return "\(name), tonight still to come"
        case .none: return "\(name), no night tracked"
        }
    }
}

/// The small streak line on the Tonight card.
struct StreakLine: View {
    let streak: SleepStreak

    var body: some View {
        HStack(spacing: 8) {
            StreakFlame(count: streak.current, size: 15)
            Text(streak.current > 0 ? "\(streak.current)-night streak" : "No streak yet")
                .font(.subheadline.weight(.semibold))
            Text("· goal \(streak.goalText)").font(.subheadline)
        }
        .foregroundStyle(Brand.dawn)
        .accessibilityElement(children: .combine)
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
        Tile {
            HStack(spacing: 14) {
                StreakFlame(count: shown, size: 34, bump: bump)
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
        }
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

/// This week in plain words: one sentence, then a bar a day against the goal line.
struct WeekInBedCard: View {
    let streak: SleepStreak
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    private var tracked: [TimeInterval] { streak.week.compactMap(\.inBed) }
    private var hits: Int { streak.week.filter { $0.mark == .hit }.count }

    private var sentence: String {
        guard !tracked.isEmpty else { return "No nights this week yet. Start sleep tonight and the bars fill in." }
        let average = tracked.reduce(0, +) / Double(tracked.count)
        let nights = tracked.count == 1 ? "1 night" : "\(tracked.count) nights"
        return "You averaged \(sleepDuration(average)) in bed over \(nights). \(hits) of them reached your \(streak.goalText) goal."
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 16) {
                Text(sentence)
                    .noctis(.body, .night)
                    .fixedSize(horizontal: false, vertical: true)
                chart.frame(height: 150)
            }
        }
        .onAppear {
            if reduceMotion { shown = true } else { withAnimation(.spring(duration: 0.7, bounce: 0.2).delay(0.1)) { shown = true } }
        }
    }

    private var chart: some View {
        let top = max(streak.goal * 1.2, (tracked.max() ?? 0) * 1.05)
        return GeometryReader { geo in
            let barArea = geo.size.height - 22
            let goalY = barArea * (1 - streak.goal / top)
            ZStack(alignment: .topLeading) {
                Path { p in
                    p.move(to: CGPoint(x: 0, y: goalY))
                    p.addLine(to: CGPoint(x: geo.size.width, y: goalY))
                }
                .stroke(Brand.dawn.opacity(0.8), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))
                Text("Goal \(streak.goalText)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(Brand.dawn)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(Brand.night.opacity(0.8), in: Capsule())
                    .offset(x: geo.size.width - 92, y: goalY - 20)
                HStack(alignment: .bottom, spacing: 10) {
                    ForEach(streak.week) { day in
                        VStack(spacing: 6) {
                            ZStack(alignment: .bottom) {
                                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.white.opacity(0.06))
                                if let t = day.inBed {
                                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                                        .fill(day.mark == .hit
                                              ? AnyShapeStyle(LinearGradient(colors: [Brand.dawn, Brand.amber], startPoint: .top, endPoint: .bottom))
                                              : AnyShapeStyle(Brand.amber.opacity(0.45)))
                                        .frame(height: max(4, barArea * (shown ? t / top : 0)))
                                }
                            }
                            .frame(height: barArea)
                            Text(day.date.formatted(.dateTime.weekday(.narrow)))
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(day.mark == .today ? .white : CoachInk.soft)
                        }
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(day.date.formatted(.dateTime.weekday(.wide)) + ", "
                                            + (day.inBed.map { sleepDuration($0) + " in bed" } ?? "no night"))
                    }
                }
            }
        }
    }
}
