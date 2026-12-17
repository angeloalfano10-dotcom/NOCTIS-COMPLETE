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

    var body: some View {
        let now = adjustNow(Date())
        let review = WeeklySleepReview.build(from: sleep.book.nights, endingOn: now)
        let last = sleep.book.latest
        NavigationStack(path: $path) {
            TabPage(title: "Sleep", pushed: true) {
                if let last {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(last.title(now: now)).font(.headline).foregroundStyle(Brand.dawn)
                        Text(last.hasObservedData ? "\(roomSummary(last.observedQuietTime)) quiet" :
                             (last.observedSlotCount > 0 ? "Limited readings" : "No room readings"))
                            .font(.largeTitle.bold()).monospacedDigit()
                        Text("Room activity · \(last.start.formatted(date: .omitted, time: .shortened)) – \(last.end.formatted(date: .omitted, time: .shortened))")
                            .font(.subheadline).foregroundStyle(.secondary)
                        if last.missingDuration > 0 {
                            Text("\(roomSummary(last.missingDuration)) missing").font(.subheadline)
                        }
                        if last.totalSlotCount > 0 { RoomSoundChart(night: last) }
                        NavigationLink(value: last.id) {
                            Label("View readings", systemImage: "chart.xyaxis.line").frame(minHeight: 44)
                        }
                    }
                    LabeledSection("This week") { WeeklyReviewCard(review: review) }
                    if sleep.book.nights.count > 1 { history(now: now) }
                } else {
                    ContentUnavailableView("No nights yet", systemImage: "moon.stars",
                        description: Text("Start sleep on NOCTIS to see room activity here in the morning."))
                    StageButton(title: "Go to Tonight") { actions.tab(.tonight) }
                }
                if model.externalSleepAccess == .allowed {
                    LabeledSection("Apple Health") { ExternalHealthCard(referenceNight: last) }
                }
                HowItWorks()
            }
            .toolbar { SettingsButton() }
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

/// A night in the list: when, observed quiet duration, and a compact room-sound strip.
private struct NightRow: View {
    let night: SleepNight
    let title: String

    private var summaryLine: String {
        guard night.observedSlotCount > 0 else { return "No readings" }
        guard night.hasObservedData else { return "\(roomSummary(night.observedDuration)) with readings" }
        return "\(roomSummary(night.observedQuietTime)) quiet · \(night.coveragePercent)% coverage"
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
