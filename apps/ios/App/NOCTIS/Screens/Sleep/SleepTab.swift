import SwiftUI
import NoctisCore

func roomSummary(_ seconds: TimeInterval) -> String {
    if seconds > 0 && seconds < 60 { return "<1 min" }
    return WeeklyReviewCard.padded(seconds)
}

/// Everything the page says, worked out once for each time it is drawn.
@MainActor
private struct SleepPicture {
    let now: Date
    let nights: [SleepNight]
    let last: SleepNight?
    let alarm: Date?
    let bedtime: Date?
    let streak: SleepStreak
    let tips: [SleepTip]
    let tried: [SleepTrials.Result]
    let schedule: SleepSchedule
    let patterns: [SleepPattern]
    /// How many nights the patterns were read from.
    let read: Int

    init(sleep: SleepSession, now: Date) {
        let nights = sleep.book.nights
        let goal = SleepGoal.shared.seconds
        let feelings = Feelings.shared.byNight
        let alarm = sleep.nextAlarm?.at
        let tips = SleepCoach.tips(nights: nights, feelings: feelings, nextAlarm: alarm, now: now, goal: goal, limit: 8)
        self.now = now
        self.nights = nights
        self.alarm = alarm
        self.tips = tips
        last = sleep.book.latest
        bedtime = alarm.map { SleepCoach.bedtime(before: $0, nights: nights, goal: goal) }
        streak = SleepStreak.build(nights: nights, goal: goal, today: now)
        tried = Trials.shared.results(nights: nights, feelings: feelings, tips: tips)
        schedule = SleepSchedule.build(nights: nights)
        patterns = SleepCoach.patterns(nights: nights, feelings: feelings)
        read = min(14, nights.filter(\.isValidForReview).count)
    }

    /// From five in the afternoon until the small hours, tonight matters more than last night.
    var evening: Bool {
        let hour = Calendar.current.component(.hour, from: now)
        return hour >= 17 || hour < 4
    }
}

/// The Sleep page: last night first, in the evening tonight first; then how you slept, one thing to try, the streak and the
/// week, and what all the nights say.
struct SleepTab: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(AppModel.self) private var model
    @Binding var path: [UUID]

    var body: some View {
        let page = SleepPicture(sleep: sleep, now: adjustNow(Date()))
        NavigationStack(path: $path) {
            TabPage(title: "Sleep", pushed: true) {
                if let last = page.last {
                    nights(page, last)
                } else {
                    EmptyNights { actions.tab(.tonight) }.arrives(0)
                    FirstPlan(page: page).arrives(1)
                }
                if model.externalSleepAccess == .allowed {
                    LabeledSection("Apple Health") { ExternalHealthCard(referenceNight: page.last) }
                }
                HowItWorks()
            }
            .toolbar { SettingsButton() }
            .task(id: page.bedtime) { await BedtimeReminder.shared.schedule(bedtime: page.bedtime, streak: page.streak.current) }
            #if DEBUG
            .onAppear { Trials.shared.seedDemo(nights: sleep.book.nights) }
            #endif
            // The row that opens a night brings its own tap; coming back needs one.
            .onChange(of: path) { before, after in if after.count < before.count { Haptics.tap() } }
            .navigationDestination(for: UUID.self) { id in
                if let night = sleep.book.nights.first(where: { $0.id == id }) { NightPage(night: night) }
            }
        }
    }

    @ViewBuilder private func nights(_ page: SleepPicture, _ last: SleepNight) -> some View {
        if page.evening {
            tonight(page).arrives(0)
            lastNight(page, last).arrives(1)
            howYouSlept(page, last)
        } else {
            lastNight(page, last).arrives(0)
            howYouSlept(page, last)
            LabeledSection("One thing to try tonight") { IdeaBoard(tips: page.tips, nights: page.nights, now: page.now) }
        }
        LabeledSection("Your week") { StreakWeekCard(streak: page.streak) }
        patterns(page)
        schedule(page)
        if page.nights.count > 1 { EarlierNights(nights: Array(page.nights.dropFirst()), now: page.now) }
    }

    // MARK: Tonight, in the evening

    private func tonight(_ page: SleepPicture) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            BedtimePlan(bedtime: page.bedtime, alarm: page.alarm, streak: page.streak.current, now: page.now, leads: true)
            LabeledSection("One thing to try tonight") { IdeaBoard(tips: page.tips, nights: page.nights, now: page.now) }
            AlarmIdeasCard(nights: page.nights, schedule: page.schedule, now: page.now)
        }
        .padding(.bottom, 12)
    }

    // MARK: Last night

    private func lastNight(_ page: SleepPicture, _ last: SleepNight) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            LastNightHero(night: last, nights: page.nights, eyebrow: last.title(now: page.now), boxed: false)
            NavigationLink(value: last.id) {
                HStack(spacing: 6) {
                    Text("See the whole night").font(.subheadline.weight(.semibold)).foregroundStyle(Brand.dawn)
                    Chevron()
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
        }
    }

    @ViewBuilder private func howYouSlept(_ page: SleepPicture, _ last: SleepNight) -> some View {
        if last.hasObservedData {
            VStack(alignment: .leading, spacing: 12) {
                Tile { FeelingPicker(night: last) }
                FigureGrid(figures: SleepCoach.figures(for: last, among: page.nights))
            }
            .arrives(2)
        }
    }

    // MARK: What the nights add up to

    @ViewBuilder private func patterns(_ page: SleepPicture) -> some View {
        if !page.tried.isEmpty {
            LabeledSection("What works for you", detail: "The changes you tried, against your other nights.") {
                WhatWorksCard(results: page.tried)
            }
        }
        if page.patterns.isEmpty {
            LabeledSection("What your nights say") {
                Text("Three good nights and NOCTIS starts spotting your patterns: your calmest hours, how long you take to settle, what makes a good morning.")
                    .noctis(.body, .custom(CoachInk.soft))
                    .fixedSize(horizontal: false, vertical: true)
            }
        } else {
            LabeledSection("What your nights say", detail: "From your last \(page.read) nights with good readings.") {
                PatternList(patterns: page.patterns)
            }
        }
    }

    private func schedule(_ page: SleepPicture) -> some View {
        LabeledSection("Your schedule", detail: "Bed to getting up, the last seven nights.") {
            VStack(alignment: .leading, spacing: 12) {
                ScheduleCard(schedule: page.schedule)
                if !page.evening {
                    BedtimePlan(bedtime: page.bedtime, alarm: page.alarm, streak: page.streak.current, now: page.now)
                    AlarmIdeasCard(nights: page.nights, schedule: page.schedule, now: page.now)
                }
            }
        }
    }
}

/// Before the first night, everything that can already be set waits behind one quiet line, so the page keeps its one button.
private struct FirstPlan: View {
    let page: SleepPicture
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var open = false

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            PillButton(title: open ? "Hide the plan" : "Plan the first one", kind: .quiet) {
                withAnimation(reduceMotion ? Pace.state : Pace.settle) { open.toggle() }
            }
            if open {
                VStack(alignment: .leading, spacing: 16) {
                    BedtimePlan(bedtime: page.bedtime, alarm: page.alarm, streak: page.streak.current, now: page.now)
                    IdeaBoard(tips: page.tips, nights: page.nights, now: page.now, quiet: true)
                    AlarmIdeasCard(nights: page.nights, schedule: page.schedule, now: page.now)
                    StreakWeekCard(streak: page.streak)
                }
                .transition(.opacity)
            }
        }
    }
}

/// The nights before the last one: the newest five, and the rest when asked.
private struct EarlierNights: View {
    let nights: [SleepNight]
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var all = false
    private static let few = 5

    var body: some View {
        LabeledSection("Earlier nights") {
            Tile(padding: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(Array((all ? nights : Array(nights.prefix(Self.few))).enumerated()), id: \.element.id) { index, night in
                        if index > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                        NavigationLink(value: night.id) {
                            NightRow(night: night, title: night.title(now: now))
                        }
                        .buttonStyle(RowPressStyle())
                    }
                    if !all && nights.count > Self.few { more }
                }
            }
        }
    }

    private var more: some View {
        Button {
            withAnimation(reduceMotion ? Pace.state : Pace.settle) { all = true }
        } label: {
            Text("Show all \(nights.count)")
                .noctis(.eyebrow, .custom(Brand.dawn))
                .frame(maxWidth: .infinity, minHeight: 52)
                .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }
}

/// A night in the list: when, time in bed and how much of it was calm, and a compact room-sound strip.
private struct NightRow: View {
    let night: SleepNight
    let title: String

    private var summaryLine: String {
        guard night.observedSlotCount > 0 else { return "No readings" }
        guard night.hasObservedData else { return "\(roomSummary(night.observedDuration)) with readings" }
        return "\(roomSummary(night.inBed)) in bed · calm for \(roomSummary(night.observedQuietTime))"
    }

    var body: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.label)
                Text(summaryLine)
                    .noctis(.small, .secondary, tabular: true)
            }
            Spacer(minLength: 8)
            RoomActivityStrip(night: night).frame(width: 84, height: 30)
            Chevron()
        }
        .padding(.vertical, 12)
        .padding(.horizontal, Metric.rowPadding)
        .frame(minHeight: 60)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Opens the night")
    }
}

/// One earlier night, on its own page.
struct NightPage: View {
    let night: SleepNight
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.dismiss) private var dismiss
    @State private var confirmDelete = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 28) {
                LastNightHero(night: night, nights: sleep.book.nights, boxed: false).arrives(0)
                if night.hasObservedData {
                    VStack(alignment: .leading, spacing: 12) {
                        Tile { FeelingPicker(night: night) }
                        FigureGrid(figures: SleepCoach.figures(for: night, among: sleep.book.nights))
                    }
                    .arrives(1)
                }
                NightReport(night: night).arrives(2)
                if !sleep.book.showsSamples {
                    PillButton(title: "Delete this night", kind: .destructive) { confirmDelete = true }
                }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .leavesRoomForBar()
        .background { WeatherCanvas(quiet: true) }
        .toolbarBackground(.hidden, for: .navigationBar)
        .navigationTitle(night.title(now: adjustNow(Date())))
        .navigationBarTitleDisplayMode(.large)
        .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
                Haptics.land()
                sleep.book.delete(night.id)
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("It’s removed from this phone. NOCTIS holds the last readings until it restarts or another night begins.")
        }
    }
}

/// How the phone reads a night, in plain words. Closed at the end of the page; it opens on a tap.
private struct HowItWorks: View {
    @State private var open = false

    var body: some View {
        Tile(padding: 0) {
            DropdownRow(glyph: .info, title: "How it works", open: $open) {
                VStack(spacing: 0) {
                    RowItem(glyph: .moon, title: "NOCTIS measures room sound",
                            detail: "A quiet interval has no bursts and stays under 10 dB above the room baseline. Missing readings never count as quiet.")
                    Hairline().padding(.leading, Metric.rowInset)
                    RowItem(glyph: .shield, title: "No sleep audio saved",
                            detail: "For sleep tracking, NOCTIS keeps numbers, not audio. Coverage is the share of 30-second intervals with a usable reading, not a sleep score.")
                    Hairline().padding(.leading, Metric.rowInset)
                    RowItem(glyph: .device, title: "NOCTIS wakes you gently",
                            detail: "A wake window can let the alarm ring early based on room activity. It cannot tell who made a sound.")
                    Hairline().padding(.leading, Metric.rowInset)
                    RowItem(glyph: .info, title: "Room sound is not sleep",
                            detail: "A fan, traffic or someone else can change the readings. Room sound doesn’t tell NOCTIS whether you woke up or what sleep stage you were in.")
                }
            }
        }
    }
}
