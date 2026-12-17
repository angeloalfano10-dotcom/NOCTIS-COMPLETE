import SwiftUI
import NoctisCore

/// The nights NOCTIS has tracked: last night's length in Sora across a dark sky, NOCTIS showing how the night went, one card
/// comparing it with the week; below, the full report, the week and earlier nights.
struct SleepTab: View {
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.activePage) private var active
    @State private var path: [UUID] = []

    var body: some View {
        let now = adjustNow(Date())
        let review = WeeklySleepReview.build(from: sleep.book.nights, endingOn: now)
        let last = sleep.book.latest
        NavigationStack(path: $path) {
            StagePage(
                numerals: { last.map { Numerals.duration(Self.rest($0)) } ?? Numerals.time($0) },
                caption: { _ in last.map(Self.span) ?? "No nights yet" },
                numeralsLabel: { _ in last.map { "Last night, \(sleepDuration(Self.rest($0))) of rest" } ?? "No nights yet" },
                mood: Self.mood(last, review: review),
                active: active,
                embedded: true,
                skyTime: Self.skyTime(last, now: now)
            ) {
                panel(last: last, review: review)
            } details: {
                if let last {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(last.title(now: now)).noctis(.section).accessibilityAddTraits(.isHeader)
                        NightReport(night: last)
                    }
                    LabeledSection("Weekly review") { WeeklyReviewCard(review: review) }
                    if sleep.book.nights.count > 1 { history(now: now) }
                    LabeledSection("External sleep data") { ExternalHealthCard(referenceNight: last) }
                } else {
                    LabeledSection("Weekly review") { WeeklyReviewCard(review: review) }
                    LabeledSection("External sleep data") { ExternalHealthCard(referenceNight: nil) }
                }
                HowItWorks()
            }
            .navigationDestination(for: UUID.self) { id in
                if let night = sleep.book.nights.first(where: { $0.id == id }) { NightPage(night: night).clearsTabBar() }
            }
        }
    }

    // MARK: The card

    @ViewBuilder
    private func panel(last: SleepNight?, review: WeeklySleepReview) -> some View {
        if let last {
            let average = review.averageEstimatedDuration
            StagePanel("Last night.", soft: Self.comparison(Self.rest(last), average: average)) {
                if last.reportsStages, last.hasSleep {
                    PanelRow(label: "Deep and REM", value: sleepDuration(last.duration(of: .deep) + last.duration(of: .rem)))
                } else {
                    PanelRow(label: "Room readings", value: "\(last.coveragePercent)% of the night")
                }
                if let average { PanelRow(label: "Week average", value: sleepDuration(average)) }
                StageButton(title: "See full report") { path.append(last.id) }
            }
        } else {
            StagePanel("No nights yet.", soft: "Start sleep on NOCTIS tonight and the morning’s report is here.") {
                StageButton(title: "Go to Tonight") { actions.tab(.tonight) }
            }
        }
    }

    /// The night's rest: estimated sleep when NOCTIS could tell, the quiet time in the room otherwise.
    static func rest(_ night: SleepNight) -> TimeInterval {
        night.reportsStages && night.hasSleep ? night.asleep : night.observedQuietTime
    }

    static func span(_ night: SleepNight) -> String {
        let from = (night.fellAsleep ?? night.start).formatted(date: .omitted, time: .shortened)
        let to = (night.wokeUp ?? night.end).formatted(date: .omitted, time: .shortened)
        return "\(from) to \(to) · \(sleepDuration(rest(night)))"
    }

    static func comparison(_ rest: TimeInterval, average: TimeInterval?) -> String? {
        guard let average, average > 0 else { return nil }
        let difference = rest - average
        if difference > 20 * 60 { return "Longer than your week." }
        if difference < -20 * 60 { return "Shorter than your week." }
        return "About your usual."
    }

    /// The page shows the sky as it was in the middle of last night, moon and all; before the first night, 2 AM.
    static func skyTime(_ night: SleepNight?, now: Date) -> Date {
        if let night { return night.start.addingTimeInterval(night.end.timeIntervalSince(night.start) / 2) }
        let twoAM = Calendar.current.date(bySettingHour: 2, minute: 0, second: 0, of: now) ?? now
        return twoAM > now ? twoAM.addingTimeInterval(-86_400) : twoAM
    }

    /// Happy after a good night, sad after a short one, still asleep before the first.
    static func mood(_ night: SleepNight?, review: WeeklySleepReview) -> StageMood {
        guard let night else { return .closed }
        let rest = rest(night)
        if rest >= 7 * 3600 { return .happy }
        if rest < 6 * 3600 { return .sad }
        return .open
    }

    // MARK: Every night

    private func history(now: Date) -> some View {
        LabeledSection("Earlier nights") {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    ForEach(Array(sleep.book.nights.dropFirst().prefix(30).enumerated()), id: \.element.id) { index, night in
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

/// A night in the list: when, observed quiet duration, and a compact room-sound strip.
private struct NightRow: View {
    let night: SleepNight
    let title: String

    private var summaryLine: String {
        guard night.observedSlotCount > 0 else { return "No readings" }
        guard night.hasObservedData else { return "\(roomTime(night.observedDuration)) with readings" }
        return "\(roomTime(night.observedQuietTime)) quiet · \(night.coveragePercent)% coverage"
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
