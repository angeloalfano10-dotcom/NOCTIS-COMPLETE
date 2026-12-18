import SwiftUI
import UserNotifications
import NoctisCore

// MARK: - What the person promised to try

/// "I'll try it tonight", kept on the phone: the tip and when it was tapped. The morning after, and on the Sleep page,
/// NOCTIS compares those nights with the others.
@MainActor @Observable
final class Trials {
    static let shared = Trials()
    private static let key = "noctis.trials"
    private(set) var promises: [String: [Date]] = [:]
    /// The demo's promises live only in memory, so the screenshot tests never touch the real ones.
    private var demo = false

    init() {
        #if DEBUG
        if Demo.scenario != nil { demo = true; return }
        #endif
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode([String: [Date]].self, from: data) {
            promises = saved
        }
    }

    func promise(_ tip: String, at now: Date = Date()) {
        promises[tip, default: []].append(now)
        // Keep the last 60 promises of each tip: two months of nights is plenty to compare.
        promises[tip] = Array(promises[tip]!.suffix(60))
        save()
    }

    /// Testing mode: forgets every promise.
    func forgetAll() {
        promises = [:]
        save()
    }

    /// Takes back tonight's promise, when it was tapped by mistake.
    func cancel(_ tip: String, now: Date = Date()) {
        guard var dates = promises[tip], let last = dates.last, now.timeIntervalSince(last) < 20 * 3600 else { return }
        dates.removeLast()
        promises[tip] = dates.isEmpty ? nil : dates
        save()
    }

    func pending(_ tip: String, nights: [SleepNight], now: Date) -> Bool {
        SleepTrials.pending(tip, promises: promises, nights: nights, now: now)
    }

    /// The tip promised for `night`, if any.
    func tip(for night: SleepNight) -> String? {
        promises.first { _, dates in dates.contains { SleepTrials.night(for: $0, in: [night]) != nil } }?.key
    }

    func results(nights: [SleepNight], feelings: [UUID: MorningFeeling], tips: [SleepTip]) -> [SleepTrials.Result] {
        let names = Dictionary(tips.map { ($0.id, (title: $0.title, symbol: $0.symbol)) }, uniquingKeysWith: { a, _ in a })
        return SleepTrials.results(promises: promises, tips: names, nights: nights, feelings: feelings)
    }

    #if DEBUG
    /// The sample week: screens down tried on three of its nights, so the page shows a result.
    func seedDemo(nights: [SleepNight]) {
        guard demo, promises.isEmpty else { return }
        let sorted = nights.filter(\.isValidForReview).sorted { $0.start > $1.start }
        let picks = [1, 3, 5].compactMap { sorted.indices.contains($0) ? sorted[$0].start.addingTimeInterval(-1800) : nil }
        if !picks.isEmpty { promises["settle"] = picks }
    }
    #endif

    private func save() {
        guard !demo else { return }
        UserDefaults.standard.set(try? JSONEncoder().encode(promises), forKey: Self.key)
    }
}

// MARK: - Bedtime reminder

/// One notification, 30 minutes before tonight's bedtime. It is rescheduled whenever the alarm or the goal changes.
@MainActor @Observable
final class BedtimeReminder {
    static let shared = BedtimeReminder()
    private static let key = "noctis.bedtimeReminder"
    private static let id = "noctis.bedtime"
    static let lead: TimeInterval = 30 * 60

    private(set) var on: Bool
    /// False once the person said no to notifications in Settings.
    private(set) var allowed = true

    init() {
        on = UserDefaults.standard.bool(forKey: Self.key)
        #if DEBUG
        if Demo.scenario != nil { on = true }
        #endif
    }

    func set(_ wanted: Bool, bedtime: Date?, streak: Int) async {
        if wanted {
            let center = UNUserNotificationCenter.current()
            let granted = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            allowed = granted
            on = granted
        } else {
            on = false
        }
        UserDefaults.standard.set(on, forKey: Self.key)
        await schedule(bedtime: bedtime, streak: streak)
    }

    func schedule(bedtime: Date?, streak: Int) async {
        #if DEBUG
        if Demo.scenario != nil { return }
        #endif
        let center = UNUserNotificationCenter.current()
        center.removePendingNotificationRequests(withIdentifiers: [Self.id])
        guard on, let bedtime else { return }
        let at = bedtime.addingTimeInterval(-Self.lead)
        guard at > Date().addingTimeInterval(60) else { return }
        let content = UNMutableNotificationContent()
        content.title = "Bed in 30 minutes"
        let time = bedtime.formatted(date: .omitted, time: .shortened)
        content.body = streak > 0
            ? "In bed by \(time) keeps your \(streak)-night streak going. Time to put the phone down soon."
            : "In bed by \(time) gets you your full goal. Time to put the phone down soon."
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute], from: at)
        let request = UNNotificationRequest(identifier: Self.id, content: content,
                                            trigger: UNCalendarNotificationTrigger(dateMatching: parts, repeats: false))
        try? await center.add(request)
    }
}

// MARK: - Tonight's plan

/// The top of the Sleep page: what to do tonight. A bedtime worked out from the alarm, the goal and how long the person
/// takes to settle; one change to try, picked from their own nights, with the numbers that picked it; a reminder.
struct TonightPlanCard: View {
    let bedtime: Date?
    let alarm: Date?
    let tips: [SleepTip]
    let nights: [SleepNight]
    let streak: Int
    let now: Date

    @State private var trials = Trials.shared
    @State private var reminder = BedtimeReminder.shared
    @State private var goal = SleepGoal.shared
    @State private var index = 0

    private var ideas: [SleepTip] { tips.filter { $0.id != "bedtime" } }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 16) {
                bedtimeBlock
                if !ideas.isEmpty {
                    Hairline()
                    idea(ideas[index % ideas.count])
                }
            }
        }
    }

    @ViewBuilder private var bedtimeBlock: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Tonight’s plan", systemImage: "moon.zzz.fill")
                .noctis(.eyebrow, .custom(Brand.dawn))
            if let bedtime, let alarm, bedtime > now {
                let bits = bedtime.formatted(date: .omitted, time: .shortened).split(separator: " ", maxSplits: 1).map(String.init)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("In bed by").noctis(.section, .night)
                    Text(bits.first ?? "")
                        .font(.sora(44, .light, relativeTo: .largeTitle))
                        .foregroundStyle(.white)
                        .monospacedDigit()
                    if bits.count == 2 { Text(bits[1]).font(.sora(18, .light, relativeTo: .title3)).foregroundStyle(.white) }
                }
                .lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityElement(children: .combine)
                Text("That gives you your \(sleepDuration(goal.seconds)) goal before the \(alarm.formatted(date: .omitted, time: .shortened)) alarm, plus the time you usually take to fall asleep.")
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: Binding(get: { reminder.on }, set: { wanted in
                    Haptics.tap()
                    Task { await reminder.set(wanted, bedtime: bedtime, streak: streak) }
                })) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Remind me 30 minutes before").noctis(.label, .night)
                        if !reminder.allowed {
                            Text("Notifications are off for NOCTIS. Turn them on in Settings.")
                                .noctis(.footnote, .custom(Brand.amber))
                        }
                    }
                }
                .tint(Brand.dawn)
                .padding(.top, 4)
            } else if let alarm, alarm > now {
                Text("Get to bed now").noctis(.hero, .night)
                Text("It’s past the time that gives you your full \(sleepDuration(goal.seconds)) before the \(alarm.formatted(date: .omitted, time: .shortened)) alarm. Every minute still counts.")
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Text("Set an alarm on NOCTIS").noctis(.section, .night)
                Text("Then this plan picks the bedtime that gives you your \(sleepDuration(goal.seconds)) goal.")
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private func idea(_ tip: SleepTip) -> some View {
        let promised = trials.pending(tip.id, nights: nights, now: now)
        return VStack(alignment: .leading, spacing: 10) {
            Text("Try one thing tonight").noctis(.eyebrow, .custom(Brand.dawn))
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: tip.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 42, height: 42)
                    .background(Brand.dawn, in: Circle())
                VStack(alignment: .leading, spacing: 6) {
                    Text(tip.title).noctis(.section, .night).fixedSize(horizontal: false, vertical: true)
                    Text(tip.because).noctis(.small, .custom(Brand.dawn)).fixedSize(horizontal: false, vertical: true)
                    Text(tip.howTo).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            .id(tip.id)
            .transition(.asymmetric(insertion: .move(edge: .trailing).combined(with: .opacity), removal: .opacity))
            if promised {
                HStack(spacing: 10) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(CoachInk.better).font(.title3)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("You’re trying it tonight").noctis(.headline, .night)
                        Text("Tomorrow morning NOCTIS tells you if it made a difference.")
                            .noctis(.footnote, .custom(CoachInk.soft))
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 8)
                    Button("Undo") {
                        Haptics.tap()
                        withAnimation(.snappy) { trials.cancel(tip.id, now: Date()) }
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.dawn)
                }
                .padding(12)
                .background(CoachInk.better.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .transition(.scale(scale: 0.96).combined(with: .opacity))
            } else {
                HStack(spacing: 10) {
                    StageButton(title: "I’ll try it tonight") {
                        withAnimation(.snappy) { trials.promise(tip.id, at: Date()) }
                        Haptics.success()
                    }
                    if ideas.count > 1 {
                        Button {
                            Haptics.tap()
                            withAnimation(.snappy) { index += 1 }
                        } label: {
                            Label("Another idea", systemImage: "arrow.triangle.2.circlepath")
                                .labelStyle(.iconOnly)
                                .font(.headline)
                                .foregroundStyle(.white)
                                .frame(width: 52, height: 52)
                                .background(CoachInk.iconWell, in: Circle())
                                .overlay(Circle().strokeBorder(.white.opacity(0.15), lineWidth: 0.5))
                        }
                        .accessibilityLabel("Another idea")
                    }
                }
            }
        }
    }
}

// MARK: - What works for you

/// Every change the person tried, and what their nights say about it: the proof, in two bars.
struct WhatWorksCard: View {
    let results: [SleepTrials.Result]
    @State private var shown = false

    var body: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                ForEach(Array(results.enumerated()), id: \.element.id) { index, r in
                    if index > 0 { Hairline().padding(.leading, 62) }
                    TrialRow(result: r, shown: shown)
                        .padding(.horizontal, Metric.rowPadding)
                        .padding(.vertical, 14)
                }
            }
        }
        .onAppear { withAnimation(.smooth(duration: 0.9).delay(0.2)) { shown = true } }
    }
}

struct TrialRow: View {
    let result: SleepTrials.Result
    var shown = true

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: result.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Brand.dawn)
                .frame(width: 32, height: 32)
                .background(CoachInk.iconWell, in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline) {
                    Text(result.title).noctis(.headline, .night).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 8)
                    chip
                }
                Text(result.line).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                if result.verdict != .tooSoon, let a = result.triedValue, let b = result.otherValue {
                    TrialBars(tried: a, others: b, color: color, shown: shown)
                        .padding(.top, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var color: Color {
        switch result.verdict {
        case .helped: return CoachInk.better
        case .worse: return CoachInk.worse
        default: return .white.opacity(0.8)
        }
    }

    private var chip: some View {
        let text: String
        switch result.verdict {
        case .helped: text = "Works for you"
        case .same: text = "No difference yet"
        case .worse: text = "Not for you"
        case .tooSoon: text = "Too soon to tell"
        }
        return Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(result.verdict == .tooSoon ? CoachInk.soft : color)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background((result.verdict == .tooSoon ? Color.white : color).opacity(0.14), in: Capsule())
            .fixedSize()
    }
}

/// Tried nights against the rest. Longer means more of what was measured; the sentence above says which way is good.
private struct TrialBars: View {
    let tried: Double
    let others: Double
    let color: Color
    let shown: Bool

    var body: some View {
        let top = max(tried, others, 0.0001)
        VStack(alignment: .leading, spacing: 5) {
            bar("Tried it", tried / top, color)
            bar("Other nights", others / top, Color.white.opacity(0.5))
        }
        .accessibilityHidden(true)
    }

    private func bar(_ label: String, _ fraction: Double, _ fill: Color) -> some View {
        HStack(spacing: 8) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(CoachInk.soft).frame(width: 78, alignment: .leading)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.08))
                    Capsule().fill(fill).frame(width: max(6, geo.size.width * (shown ? fraction : 0)))
                }
            }
            .frame(height: 6)
        }
    }
}

/// The morning after a promise: what was tried and, when there are nights enough, whether it is working.
struct TrialMorning: View {
    let night: SleepNight
    let nights: [SleepNight]
    @State private var trials = Trials.shared

    var body: some View {
        if let tip = trials.tip(for: night),
           let result = trials.results(nights: nights, feelings: Feelings.shared.byNight, tips: []).first(where: { $0.id == tip }) {
            LabeledSection("You tried something new") {
                Tile { TrialRow(result: result) }
            }
        }
    }
}

// MARK: - Alarm ideas

/// Wake times that fit the person's bedtime: the one that gives their goal, and ones that end a sleep cycle. One tap sets
/// it on NOCTIS (the alarm sheet opens with the time filled in).
struct AlarmIdeasCard: View {
    let nights: [SleepNight]
    let schedule: SleepSchedule
    let now: Date
    @Environment(\.noctisActions) private var actions
    @State private var goal = SleepGoal.shared

    var body: some View {
        let (bed, why) = bedtime
        let settles = nights.compactMap(\.latency)
        let settle = settles.isEmpty ? 15 * 60 : min(45 * 60, settles.reduce(0, +) / Double(settles.count))
        let ideas = AlarmIdea.ideas(bedtime: bed, settle: settle, goal: goal.seconds) {
            $0.formatted(date: .omitted, time: .shortened)
        }
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                Label("Alarm ideas for tomorrow", systemImage: "alarm.waves.left.and.right.fill")
                    .noctis(.eyebrow, .custom(Brand.dawn))
                Text(why).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                VStack(spacing: 10) {
                    ForEach(ideas) { idea in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(idea.title)
                                    .font(.sora(idea.best ? 30 : 24, .light, relativeTo: .title))
                                    .foregroundStyle(.white)
                                    .monospacedDigit()
                                Text(idea.detail).noctis(.footnote, .custom(idea.best ? Brand.dawn : CoachInk.soft))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 8)
                            Button {
                                Haptics.tap()
                                actions.newAlarm(idea.hour, idea.minute)
                            } label: {
                                Text("Set").font(.headline)
                                    .foregroundStyle(idea.best ? Brand.ink : .white)
                                    .frame(minWidth: 64, minHeight: 44)
                                    .background(idea.best ? Brand.dawn : CoachInk.iconWell, in: Capsule())
                            }
                            .accessibilityLabel("Set an alarm for \(idea.title)")
                        }
                        .padding(12)
                        .background(Color.white.opacity(idea.best ? 0.07 : 0.03), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                }
                Text("Waking at the end of a sleep cycle (about every 90 minutes) often feels lighter. It’s a rule of thumb, not a measurement.")
                    .noctis(.footnote, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The bedtime the ideas start from, and the sentence that says which one it is.
    private var bedtime: (Date, String) {
        let calendar = Calendar.current
        if let usual = schedule.usualBed,
           let next = calendar.nextDate(after: now.addingTimeInterval(-3600), matching: usual, matchingPolicy: .nextTime) {
            let text = next.formatted(date: .omitted, time: .shortened)
            return (next, "If you’re in bed around \(text), your usual time:")
        }
        let hour = calendar.component(.hour, from: now)
        if hour >= 20 || hour < 3 {
            let t = now.timeIntervalSinceReferenceDate
            let soon = Date(timeIntervalSinceReferenceDate: (t / 900).rounded(.up) * 900)
            return (soon, "If you go to bed at \(soon.formatted(date: .omitted, time: .shortened)):")
        }
        let eleven = calendar.nextDate(after: now, matching: DateComponents(hour: 23, minute: 0), matchingPolicy: .nextTime) ?? now
        return (eleven, "If you go to bed at 11 PM:")
    }
}

// MARK: - Your schedule

/// When you went to bed and got up, the last seven nights, as bars on a clock: the steadier they line up, the better.
struct ScheduleCard: View {
    let schedule: SleepSchedule
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                if let bed = schedule.usualBed, let up = schedule.usualUp {
                    Text("You usually go to bed around \(text(bed)) and get up around \(text(up)).")
                        .noctis(.headline, .night)
                        .fixedSize(horizontal: false, vertical: true)
                    if let steadiness = schedule.steadiness {
                        Text(steadiness).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Three nights and NOCTIS shows your usual bedtime and how steady it is.")
                        .noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                }
                if !schedule.nights.isEmpty { chart }
            }
        }
        .onAppear { withAnimation(reduceMotion ? nil : .smooth(duration: 0.9).delay(0.15)) { shown = true } }
    }

    private var chart: some View {
        let lo = max(6 * 60, (schedule.nights.map(\.bed).min() ?? 600) - 45)
        let hi = min(24 * 60, (schedule.nights.map(\.up).max() ?? 1140) + 45)
        let span = max(hi - lo, 60)
        return VStack(spacing: 7) {
            ForEach(schedule.nights) { n in
                HStack(spacing: 10) {
                    Text(n.start.addingTimeInterval(12 * 3600).formatted(.dateTime.weekday(.abbreviated)))
                        .font(.caption.weight(.semibold)).foregroundStyle(CoachInk.soft)
                        .frame(width: 34, alignment: .leading)
                    GeometryReader { geo in
                        let x0 = (n.bed - lo) / span * geo.size.width, x1 = (n.up - lo) / span * geo.size.width
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.06))
                            Capsule()
                                .fill(LinearGradient(colors: [Color(hex: 0x7C8CFF), Brand.dawn], startPoint: .leading, endPoint: .trailing))
                                .frame(width: max(8, (x1 - x0) * (shown ? 1 : 0.05)))
                                .offset(x: x0)
                        }
                    }
                    .frame(height: 12)
                }
                .accessibilityElement()
                .accessibilityLabel("\(n.start.formatted(date: .abbreviated, time: .shortened)) to \(n.end.formatted(date: .omitted, time: .shortened))")
            }
            HStack {
                Text(label(lo)); Spacer(); Text(label((lo + hi) / 2)); Spacer(); Text(label(hi))
            }
            .font(.caption2.weight(.medium)).foregroundStyle(CoachInk.soft)
            .padding(.leading, 44)
        }
    }

    private func text(_ c: DateComponents) -> String {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: c.hour, minute: c.minute))?
            .formatted(date: .omitted, time: .shortened) ?? ""
    }

    private func label(_ afterNoon: Double) -> String {
        let m = (Int(afterNoon) + 12 * 60) % (24 * 60)
        return text(DateComponents(hour: m / 60, minute: (m % 60) / 15 * 15))
    }
}
