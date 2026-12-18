import SwiftUI
import NoctisCore

func roomSummary(_ seconds: TimeInterval) -> String {
    if seconds > 0 && seconds < 60 { return "<1 min" }
    return WeeklyReviewCard.padded(seconds)
}

struct SleepTab: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(AppModel.self) private var model
    @State private var path: [UUID] = []

    @State private var feelings = Feelings.shared
    @State private var goal = SleepGoal.shared
    @State private var trials = Trials.shared

    var body: some View {
        let now = adjustNow(Date())
        let nights = sleep.book.nights
        let streak = SleepStreak.build(nights: nights, goal: goal.seconds, today: now)
        let last = sleep.book.latest
        let alarm = sleep.nextAlarm?.at
        let tips = SleepCoach.tips(nights: nights, feelings: feelings.byNight, nextAlarm: alarm, now: now,
                                   goal: goal.seconds, limit: 8)
        let bedtime = alarm.map { SleepCoach.bedtime(before: $0, nights: nights, goal: goal.seconds) }
        let tried = trials.results(nights: nights, feelings: feelings.byNight, tips: tips)
        let schedule = SleepSchedule.build(nights: nights)
        let patterns = SleepCoach.patterns(nights: nights, feelings: feelings.byNight)
        NavigationStack(path: $path) {
            TabPage(title: "Sleep", pushed: true) {
                TonightPlanCard(bedtime: bedtime, alarm: alarm, tips: tips, nights: nights, streak: streak.current, now: now)
                AlarmIdeasCard(nights: nights, schedule: schedule, now: now)
                StreakCard(streak: streak)
                LabeledSection("Your schedule", detail: "Bed to getting up, the last seven nights.") { ScheduleCard(schedule: schedule) }
                if let last {
                    VStack(alignment: .leading, spacing: 12) {
                        NavigationLink(value: last.id) {
                            LastNightHero(night: last, nights: nights, eyebrow: last.title(now: now))
                        }
                        .buttonStyle(PressStyle())
                        .accessibilityHint("Opens the whole night")
                        if last.hasObservedData {
                            FigureGrid(figures: SleepCoach.figures(for: last, among: nights))
                        }
                    }
                    if last.hasObservedData {
                        Tile { FeelingPicker(night: last) }
                    }
                    if !tried.isEmpty {
                        LabeledSection("What works for you", detail: "The changes you tried, against your other nights.") {
                            WhatWorksCard(results: tried)
                        }
                    }
                    LabeledSection("This week") { WeekInBedCard(streak: streak) }
                    if !patterns.isEmpty {
                        LabeledSection("What your nights say", detail: "From your last \(min(14, nights.filter(\.isValidForReview).count)) nights with good readings.") {
                            PatternList(patterns: patterns)
                        }
                    } else {
                        LabeledSection("What your nights say") {
                            Tile {
                                Text("Three good nights and NOCTIS starts spotting your patterns: your calmest hours, how long you take to settle, what makes a good morning.")
                                    .noctis(.body, .custom(CoachInk.soft))
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    if nights.count > 1 { history(now: now) }
                } else {
                    VStack(spacing: 16) {
                        DeviceView(mood: .sleep, interactive: false).frame(width: 120)
                        Text("No nights yet").noctis(.hero, .night)
                        Text("Tap Start sleep tonight and leave NOCTIS by the bed. In the morning this page fills up with how the night went and what to try next.")
                            .noctis(.body, .custom(CoachInk.soft))
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                        StageButton(title: "Go to Tonight") { actions.tab(.tonight) }
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 24)
                }
                if model.externalSleepAccess == .allowed {
                    LabeledSection("Apple Health") { ExternalHealthCard(referenceNight: last) }
                }
                HowItWorks()
            }
            .toolbar { SettingsButton() }
            .task(id: bedtime) { await BedtimeReminder.shared.schedule(bedtime: bedtime, streak: streak.current) }
            #if DEBUG
            .onAppear { trials.seedDemo(nights: nights) }
            #endif
            .onChange(of: path) { _, _ in Haptics.tap() }
            .navigationDestination(for: UUID.self) { id in
                if let night = sleep.book.nights.first(where: { $0.id == id }) { NightPage(night: night) }
            }
        }
    }

    // MARK: Every night

    private func history(now: Date) -> some View {
        LabeledSection("Earlier nights") {
            Tile(padding: 0) {
                LazyVStack(spacing: 0) {
                    ForEach(Array(sleep.book.nights.dropFirst().enumerated()), id: \.element.id) { index, night in
                        if index > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                        NavigationLink(value: night.id) {
                            NightRow(night: night, title: night.title(now: now))
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
            }
        }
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
            RoomActivityStrip(night: night).frame(width: 84, height: 22)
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
                VStack(alignment: .leading, spacing: 12) {
                    LastNightHero(night: night, nights: sleep.book.nights)
                    if night.hasObservedData {
                        FigureGrid(figures: SleepCoach.figures(for: night, among: sleep.book.nights))
                        Tile { FeelingPicker(night: night) }
                    }
                }
                NightReport(night: night)
                if !sleep.book.showsSamples {
                    PillButton(title: "Delete this night", kind: .destructive) { confirmDelete = true }
                }
            }
            .padding(.horizontal, Metric.margin)
            .padding(.top, 6)
            .padding(.bottom, 32)
        }
        .background(Ink.page)
        .navigationTitle(night.title(now: adjustNow(Date())))
        .navigationBarTitleDisplayMode(.large)
        .confirmationDialog("Delete this night?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) {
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
