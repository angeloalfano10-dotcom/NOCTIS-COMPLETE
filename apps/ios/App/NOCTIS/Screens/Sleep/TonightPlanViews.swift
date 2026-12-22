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

/// Tonight's bedtime, worked out from the alarm, the goal and how long the person takes to settle, and the reminder before it.
/// `leads` sets it straight on the page as the evening's headline; otherwise it is a card further down.
struct BedtimePlan: View {
    let bedtime: Date?
    let alarm: Date?
    let streak: Int
    let now: Date
    var leads = false

    @State private var reminder = BedtimeReminder.shared
    @State private var goal = SleepGoal.shared

    var body: some View {
        if leads {
            plan.frame(maxWidth: .infinity, alignment: .leading)
        } else {
            Tile { plan }
        }
    }

    private var plan: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("Tonight’s plan", systemImage: "moon.zzz.fill")
                .noctis(.eyebrow, .custom(Brand.dawn))
            if let bedtime, let alarm, bedtime > now {
                Text("In bed by").noctis(.section, .night).accessibilityHidden(true)
                BigTime(date: bedtime, size: leads ? 78 : 60)
                    .foregroundStyle(.white)
                    .accessibilityLabel("In bed by \(bedtime.formatted(date: .omitted, time: .shortened))")
                Text("That gives you your \(sleepDuration(goal.seconds)) goal before the \(alarm.formatted(date: .omitted, time: .shortened)) alarm, plus the time you usually take to fall asleep.")
                    .noctis(.small, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
                remind(bedtime)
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

    private func remind(_ bedtime: Date) -> some View {
        Toggle(isOn: Binding(get: { reminder.on }, set: { wanted in
            Haptics.selection()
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
        .frame(minHeight: 44)
        .padding(.top, 6)
    }
}

/// The one change most worth trying tonight, picked from the person's own nights with the numbers that picked it. The others
/// wait behind "More ideas". `quiet` leaves the page's big button to something else.
struct IdeaBoard: View {
    let tips: [SleepTip]
    let nights: [SleepNight]
    let now: Date
    var quiet = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var trials = Trials.shared
    @State private var open = false
    @State private var rings = 0

    private var ideas: [SleepTip] { tips.filter { $0.id != "bedtime" } }

    private func promised(_ tip: SleepTip) -> Bool { trials.pending(tip.id, nights: nights, now: now) }

    var body: some View {
        // A change already promised for tonight leads.
        if let first = ideas.first(where: { promised($0) }) ?? ideas.first {
            Tile(padding: 0) {
                VStack(alignment: .leading, spacing: 0) {
                    lead(first).padding(Metric.cardPadding)
                    if ideas.count > 1 {
                        Hairline().padding(.leading, Metric.rowPadding)
                        DropdownRow(title: "More ideas", open: $open) {
                            VStack(spacing: 0) {
                                ForEach(ideas.filter { $0.id != first.id }) { tip in
                                    Hairline().padding(.leading, 62)
                                    other(tip)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    private func lead(_ tip: SleepTip) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: tip.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Brand.ink)
                    .frame(width: 44, height: 44)
                    .background(Brand.dawn, in: Circle())
                    .background { LampRings(trigger: rings).frame(width: 130, height: 130) }
                VStack(alignment: .leading, spacing: 6) {
                    Text(tip.title).noctis(.section, .night).fixedSize(horizontal: false, vertical: true)
                    Text(tip.because).noctis(.small, .custom(Brand.dawn)).fixedSize(horizontal: false, vertical: true)
                    Text(tip.howTo).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                }
            }
            .accessibilityElement(children: .combine)
            if promised(tip) {
                kept(tip)
            } else if quiet {
                SmallPill(title: "I’ll try it tonight") { promise(tip) }
            } else {
                StageButton(title: "I’ll try it tonight") { promise(tip) }
                    .padding(.horizontal, -12)
            }
        }
        .id(tip.id)
        .transition(.opacity)
    }

    private func kept(_ tip: SleepTip) -> some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.circle.fill").foregroundStyle(CoachInk.better).font(.title3)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text("You’re trying it tonight").noctis(.headline, .night)
                    .fixedSize(horizontal: false, vertical: true)
                Text("Tomorrow morning NOCTIS tells you if it made a difference.")
                    .noctis(.footnote, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            undo(tip)
        }
        .transition(.scale(scale: reduceMotion ? 1 : 0.96).combined(with: .opacity))
    }

    private func other(_ tip: SleepTip) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Image(systemName: tip.symbol)
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Brand.dawn)
                .frame(width: 32, height: 32)
                .background(CoachInk.iconWell, in: Circle())
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(tip.title).noctis(.headline, .night).fixedSize(horizontal: false, vertical: true)
                    Text(tip.because).noctis(.small, .custom(Brand.dawn)).fixedSize(horizontal: false, vertical: true)
                    Text(tip.howTo).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
                if promised(tip) {
                    HStack(spacing: 4) {
                        Text("You’re trying it tonight").noctis(.eyebrow, .custom(CoachInk.better))
                        undo(tip)
                    }
                } else {
                    SmallPill(title: "I’ll try it tonight") { promise(tip) }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, Metric.rowPadding)
        .padding(.vertical, 14)
    }

    private func undo(_ tip: SleepTip) -> some View {
        Button {
            withAnimation(reduceMotion ? Pace.state : Pace.settle) { trials.cancel(tip.id, now: Date()) }
        } label: {
            Text("Undo")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Brand.dawn)
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel("Undo, \(tip.title)")
    }

    private func promise(_ tip: SleepTip) {
        withAnimation(reduceMotion ? Pace.state : Pace.settle) { trials.promise(tip.id, at: Date()) }
        rings += 1
        Haptics.success()
    }
}

// MARK: - What works for you

/// Every change the person tried, and what their nights say about it: the proof, in two bars.
struct WhatWorksCard: View {
    let results: [SleepTrials.Result]
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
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
        .whenFirstSeen { withAnimation(reduceMotion ? nil : .smooth(duration: 0.9).delay(0.2)) { shown = true } }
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
/// it on NOCTIS (the alarm sheet opens with the time filled in). Closed until asked for.
struct AlarmIdeasCard: View {
    let nights: [SleepNight]
    let schedule: SleepSchedule
    let now: Date
    @Environment(\.noctisActions) private var actions
    @State private var goal = SleepGoal.shared
    @State private var open = false

    private var ideas: [AlarmIdea] {
        let settles = nights.compactMap(\.latency)
        let settle = settles.isEmpty ? 15 * 60 : min(45 * 60, settles.reduce(0, +) / Double(settles.count))
        return AlarmIdea.ideas(bedtime: bedtime.0, settle: settle, goal: goal.seconds) {
            $0.formatted(date: .omitted, time: .shortened)
        }
    }

    var body: some View {
        Tile(padding: 0) {
            DropdownRow(glyph: .sun, title: "Alarm ideas for tomorrow", open: $open) {
                VStack(alignment: .leading, spacing: 0) {
                    Text(bedtime.1).noctis(.small, .custom(CoachInk.soft)).fixedSize(horizontal: false, vertical: true)
                        .padding(.bottom, 6)
                    ForEach(ideas) { idea in
                        row(idea)
                        Hairline()
                    }
                    Text("Waking at the end of a sleep cycle (about every 90 minutes) often feels lighter. It’s a rule of thumb, not a measurement.")
                        .noctis(.footnote, .custom(CoachInk.soft))
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.top, 12)
                }
                .padding(.horizontal, Metric.rowPadding)
                .padding(.bottom, 8)
            }
        }
    }

    private func row(_ idea: AlarmIdea) -> some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(idea.title)
                    .font(.sora(idea.best ? 34 : 25, .light, relativeTo: .title))
                    .foregroundStyle(.white)
                    .monospacedDigit()
                Text(idea.detail).noctis(.footnote, .custom(idea.best ? Brand.dawn : CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button {
                actions.newAlarm(idea.hour, idea.minute)
            } label: {
                Text("Set").font(.headline)
                    .foregroundStyle(idea.best ? Brand.ink : .white)
                    .frame(minWidth: 64, minHeight: 44)
                    .background(idea.best ? Brand.dawn : CoachInk.iconWell, in: Capsule())
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel("Set an alarm for \(idea.title)")
        }
        .padding(.vertical, 12)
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
/// Touch a night to read it.
struct ScheduleCard: View {
    let schedule: SleepSchedule
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false
    @State private var picked: Int?
    @State private var letGo: Task<Void, Never>?

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                words
                if !schedule.nights.isEmpty { chart }
            }
        }
        .onDisappear { letGo?.cancel() }
    }

    @ViewBuilder private var words: some View {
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
    }

    private var chart: some View {
        let lo = max(6 * 60, (schedule.nights.map(\.bed).min() ?? 600) - 45)
        let hi = min(24 * 60, (schedule.nights.map(\.up).max() ?? 1140) + 45)
        return VStack(spacing: 6) {
            VStack(spacing: 0) {
                ForEach(Array(schedule.nights.enumerated()), id: \.element.id) { i, night in
                    row(night, i, from: lo, span: max(hi - lo, 60))
                }
            }
            .overlay {
                ScrubPad(onMove: { pick($0.row(of: schedule.nights.count)) },
                         onEnd: { _ in release() },
                         onTap: { spot in
                             pick(spot.row(of: schedule.nights.count))
                             release()
                         },
                         onCancel: { release() })
                    .accessibilityHidden(true)
            }
            .whenFirstSeen { shown = true }
            foot(lo, hi)
        }
    }

    private func row(_ n: SleepSchedule.Night, _ i: Int, from lo: Double, span: Double) -> some View {
        HStack(spacing: 10) {
            Text(n.start.addingTimeInterval(12 * 3600).formatted(.dateTime.weekday(.abbreviated)))
                .font(.caption.weight(.semibold)).foregroundStyle(picked == i ? .white : CoachInk.soft)
                .frame(minWidth: 34, alignment: .leading)
            GeometryReader { geo in
                let from = min(max((n.bed - lo) / span, 0), 1), to = min(max((n.up - lo) / span, 0), 1)
                let x0 = CGFloat(from) * geo.size.width
                let wide = max(8, CGFloat(to - from) * geo.size.width)
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.06))
                    Capsule()
                        .fill(LinearGradient(colors: [Color(hex: 0x7C8CFF), Brand.dawn], startPoint: .leading, endPoint: .trailing))
                        .frame(width: shown ? wide : 8)
                        .offset(x: x0)
                        .opacity(shown ? 1 : 0)
                }
            }
            .frame(height: 12)
        }
        .frame(minHeight: 24)
        .opacity(picked == nil || picked == i ? 1 : 0.4)
        .animation(reduceMotion ? nil : .smooth(duration: 0.7).delay(0.1 + 0.08 * Double(i)), value: shown)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(n.start.formatted(date: .abbreviated, time: .shortened)) to \(n.end.formatted(date: .omitted, time: .shortened))")
    }

    /// The clock under the bars, or the night under the finger.
    @ViewBuilder private func foot(_ lo: Double, _ hi: Double) -> some View {
        if let picked, schedule.nights.indices.contains(picked) {
            let n = schedule.nights[picked]
            Text("\(n.start.formatted(date: .omitted, time: .shortened)) to \(n.end.formatted(date: .omitted, time: .shortened)), \(sleepDuration(n.inBed)) in bed")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 44)
        } else {
            HStack {
                Text(label(lo)); Spacer(); Text(label((lo + hi) / 2)); Spacer(); Text(label(hi))
            }
            .font(.caption.weight(.medium)).foregroundStyle(CoachInk.soft)
            .padding(.leading, 44)
        }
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

    private func text(_ c: DateComponents) -> String {
        Calendar.current.date(from: DateComponents(year: 2026, month: 1, day: 1, hour: c.hour, minute: c.minute))?
            .formatted(date: .omitted, time: .shortened) ?? ""
    }

    private func label(_ afterNoon: Double) -> String {
        let m = (Int(afterNoon) + 12 * 60) % (24 * 60)
        return text(DateComponents(hour: m / 60, minute: (m % 60) / 15 * 15))
    }
}
