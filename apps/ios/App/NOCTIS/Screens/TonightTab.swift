import SwiftUI
import NoctisCore

/// Tonight (#02): one clear wake status, one next wake time & date, preserved confirmation time,
/// disconnected device-start guide, and one primary action reachable at all text sizes.
struct TonightTab: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @State private var starting = false
    @State private var bedtimeFixture = BedtimeSuggestionFixture.sample

    var body: some View {
        let now = adjustNow(Date())
        let presentation = TonightPresentation.build(
            now: now,
            linked: model.linked,
            reach: model.reach,
            boardOffline: model.remote?.boardOffline == true,
            bedside: model.remote?.bedside == true,
            isTracking: sleep.isTracking || model.remote?.tracking == true,
            trackingStarted: sleep.started ?? model.remote?.night,
            nextAlarm: sleep.nextAlarm,
            alarmsLoaded: model.alarms != nil,
            confirmedAt: model.alarmsConfirmedAt,
            hasPendingChanges: model.hasPendingChanges,
            latestNight: sleep.book.latest
        )

        TabPage(title: "Tonight") {
            hero(now: now, presentation: presentation)
            primaryStatusCard(presentation: presentation)
            if let last = sleep.book.latest { lastNight(last, now: now) }
            bedtimePlanPreview
            LabeledSection("Tomorrow morning") { morningCard(now: now) }
            checklist
            LabeledSection("Try saying") { phrases }
        }
    }

    // MARK: - Single Next-Wake & Action Card (#02)

    private func primaryStatusCard(presentation: TonightPresentation) -> some View {
        LabeledSection("Next wake") {
            Tile {
                VStack(alignment: .leading, spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        if let timeText = presentation.nextWakeTimeText {
                            Text(timeText)
                                .noctis(.big, .primary, tabular: true)
                                .fixedSize(horizontal: false, vertical: true)
                            if let dateText = presentation.nextWakeDateText {
                                Text(dateText)
                                    .noctis(.headline, .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            if let windowText = presentation.wakeWindowText {
                                Text(windowText)
                                    .noctis(.small, .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        } else {
                            Text(noAlarmHeadline(for: presentation.kind))
                                .noctis(.headline)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel(presentation.accessibilityOverview)

                    if let next = sleep.nextAlarm {
                        DawnWindow(at: next.at, minutes: next.alarm.window, sunriseMinutes: next.alarm.sunrise)
                    }

                    if let guide = presentation.deviceStartGuide {
                        Notice(text: guide, kind: .info)
                    }

                    if let error = sleep.syncError {
                        Notice(text: error, kind: .error)
                    }

                    primaryActionButton(for: presentation)

                    HStack(spacing: 10) {
                        if presentation.canEditAlarm {
                            SmallPill(title: sleep.nextAlarm == nil ? "Set alarm (#12)" : "Edit alarm") {
                                actions.editAlarm(sleep.nextAlarm?.alarm)
                            }
                        }
                        if model.linked && presentation.primaryAction != .refreshDevice {
                            SmallPill(title: "Refresh") {
                                model.refresh(force: true)
                            }
                        }
                    }

                    if let confirmedText = presentation.lastConfirmedText {
                        HStack(spacing: 6) {
                            Image(systemName: presentation.kind == .disconnected ? "wifi.slash" : "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(Ink.secondary)
                                .accessibilityHidden(true)
                            Text(confirmedText)
                                .noctis(.footnote, .secondary, tabular: true)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
        }
    }

    private func noAlarmHeadline(for kind: TonightStateKind) -> String {
        switch kind {
        case .disconnected: return model.linked ? "Device offline" : "Device not linked"
        case .stale: return "Alarms not yet confirmed"
        case .noAlarm: return "No alarm scheduled"
        default: return "No upcoming wake set"
        }
    }

    @ViewBuilder
    private func primaryActionButton(for presentation: TonightPresentation) -> some View {
        switch presentation.primaryAction {
        case .startSleep:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.moon), busy: starting) {
                starting = true
                Task {
                    await sleep.start()
                    starting = false
                    if sleep.syncError == nil { Haptics.success() } else { Haptics.warning() }
                }
            }
        case .returnToSleepMode:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.moon)) {
                if sleep.isTracking {
                    // Already tracking locally; session cover stays managed by MainView.
                } else {
                    sleep.receiveBoardNight(model.remote)
                }
            }
        case .setAlarm:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.sun)) {
                actions.editAlarm(nil)
            }
        case .refreshDevice:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.refresh), busy: model.isRefreshing) {
                model.refresh(force: true)
            }
        case .linkDevice:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.link)) {
                actions.tab(.device)
            }
        case .reviewLastNight:
            PillButton(title: presentation.primaryAction.title, icon: .glyph(.moon)) {
                actions.tab(.sleep)
            }
        }
    }

    // MARK: - Handoff Preview Fixture for #1

    private var bedtimePlanPreview: some View {
        LabeledSection("Bedtime plan preview", trailing: "Fixture #1") {
            Tile {
                VStack(alignment: .leading, spacing: 10) {
                    Text("\(bedtimeFixture.eventTitle) · \(bedtimeFixture.eventStartText)")
                        .noctis(.label)
                    Text("Suggested target bedtime \(bedtimeFixture.expectedBedtimeText) (\(bedtimeFixture.previousDayLabel)) for a \(bedtimeFixture.expectedWakeText) wake.")
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text(bedtimeFixture.explanation)
                        .noctis(.footnote, .tertiary, tabular: true)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        SmallPill(title: "Accept \(bedtimeFixture.expectedBedtimeText)", prominent: bedtimeFixture.choice == .accepted) {
                            Haptics.selection()
                            bedtimeFixture.choice = .accepted
                        }
                        SmallPill(title: "Keep current", prominent: bedtimeFixture.choice == .keptCurrent) {
                            Haptics.selection()
                            bedtimeFixture.choice = .keptCurrent
                        }
                    }
                }
            }
        }
    }

    // MARK: - Last Night (#06 Honest Summary)

    private func lastNight(_ night: SleepNight, now: Date) -> some View {
        LabeledSection(night.title(now: now)) {
            Button { actions.tab(.sleep) } label: {
                Tile {
                    HStack(spacing: 16) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(night.hasObservedData ? roomTime(night.observedQuietTime) + " quiet" : (night.observedSlotCount > 0 ? "Limited readings" : "No room readings"))
                                .noctis(.title, .primary, tabular: true)
                            Text(lastNightDetail(night))
                                .noctis(.small, .secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 8)
                        RoomActivityStrip(night: night).frame(width: 96, height: 34)
                        Chevron()
                    }
                }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityHint("Opens the Sleep tab")
        }
    }

    private func lastNightDetail(_ night: SleepNight) -> String {
        guard night.observedSlotCount > 0 else { return "No quiet time calculated" }
        return "\(night.coveragePercent)% coverage · \(roomTime(night.observedDuration)) with readings"
    }

    // MARK: - The window onto the night (#11 Visual Identity)

    private func hero(now: Date, presentation: TonightPresentation) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            NightWindow {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 8) {
                        EyeDots(color: .white, dot: 6)
                        Text(now.formatted(date: .omitted, time: .shortened))
                            .noctis(.small, .nightSecondary, tabular: true)
                        Spacer()
                        Text(stateBadge(for: presentation.kind))
                            .noctis(.footnote, .nightSecondary)
                    }
                    DeviceView(mood: presentation.eyeMood, bloom: 0.5)
                        .frame(width: 152)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(greetingLine(at: now))
                            .noctis(.hero, .night)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.isHeader)
                        Text(presentation.statusSummary)
                            .noctis(.small, .nightSecondary)
                            .fixedSize(horizontal: false, vertical: true)
                        StatusLine(onNight: true)
                    }
                }
                .padding(20)
            }
            if model.hasPendingChanges { PendingNote().padding(.horizontal, 4) }
        }
    }

    private func stateBadge(for kind: TonightStateKind) -> String {
        switch kind {
        case .morning: return "Morning"
        case .evening: return "Ready"
        case .activeTracking: return "Tracking"
        case .noAlarm: return "No alarm"
        case .stale: return "Needs refresh"
        case .disconnected: return "Offline"
        }
    }

    private func greetingLine(at now: Date) -> String {
        let greeting = Words.greeting(at: now)
        return model.name.isEmpty ? greeting + "." : greeting + ", " + model.name + "."
    }

    // MARK: - Tomorrow

    private func morningCard(now: Date) -> some View {
        Tile {
            VStack(alignment: .leading, spacing: 0) {
                weatherRow
                Hairline().padding(.vertical, 14).padding(.leading, 36)
                planRow(now: now)
                Text("NOCTIS reads you this when you wake up.")
                    .noctis(.footnote, .secondary)
                    .padding(.top, 14)
            }
        }
    }

    @ViewBuilder private var weatherRow: some View {
        if let m = model.morning, model.weatherState == .ready {
            MorningRow(glyph: .sun, title: "\(m.tempAt7)° at 7:00 · \(m.words)", detail: Words.weatherDetail(m) + " · " + m.place)
        } else {
            switch model.weatherState {
            case .loading, .ready:
                HStack(spacing: 14) {
                    EyesLoader(width: 40, color: Ink.secondary).frame(width: 22)
                    Text("Checking the forecast").noctis(.label, .secondary)
                }
                .padding(.vertical, 4)
            case .noPlace:
                Button(action: actions.place) {
                    MorningRow(glyph: .sun, title: "Forecast", detail: "Choose a place for the forecast.")
                }
                .buttonStyle(.plain)
            case .unavailable:
                HStack(alignment: .center, spacing: 8) {
                    MorningRow(glyph: .sun, title: "Forecast", detail: "Not available right now.")
                    SmallPill(title: "Try again") { model.refresh(force: true) }
                }
            }
        }
    }

    @ViewBuilder private func planRow(now: Date) -> some View {
        let calendar = model.remote?.calendar
        if calendar?.linked != true && !model.appleCalendarOn {
            Button { actions.tab(.connections) } label: {
                MorningRow(glyph: .calendar, title: "Your first plan", detail: "Connect Apple or Google Calendar and NOCTIS tells you what’s first.")
            }
            .buttonStyle(.plain)
        } else if let events = model.events {
            let tomorrow = Words.tomorrowKey(from: now)
            if let first = Words.firstEvent(on: tomorrow, in: events) {
                MorningRow(glyph: .calendar, title: "\(first.time) · \(first.title)", detail: "First on your calendar")
            } else {
                MorningRow(glyph: .calendar, title: "A free morning", detail: "Nothing on your calendar tomorrow.")
            }
        } else if model.reach == .offline {
            MorningRow(glyph: .calendar, title: "Your first plan", detail: "NOCTIS can’t be reached right now.")
        } else {
            HStack(spacing: 14) {
                EyesLoader(width: 40, color: Ink.secondary).frame(width: 22)
                Text("Looking at your calendar").noctis(.label, .secondary)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: - Setup Checklist

    private struct SetupItem: Identifiable {
        let title: String
        let glyph: GlyphData.Name
        let done: Bool
        let tab: MainTab
        var id: String { title }
    }

    private var items: [SetupItem] {
        [SetupItem(title: "Link your NOCTIS", glyph: .device, done: model.linked, tab: .device),
         SetupItem(title: "Connect Google Calendar", glyph: .calendar, done: model.remote?.calendar.linked == true, tab: .connections),
         SetupItem(title: "Connect Gmail for notes", glyph: .mail, done: model.remote?.gmail.linked == true, tab: .connections),
         SetupItem(title: "Add people NOCTIS can email", glyph: .people, done: !model.local.contacts.isEmpty, tab: .connections),
         SetupItem(title: "Tell NOCTIS about you", glyph: .person, done: !model.local.ai.about.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, tab: .assistant)]
    }

    @ViewBuilder private var checklist: some View {
        let all = items
        let left = all.filter { !$0.done }
        if !left.isEmpty {
            LabeledSection("Make NOCTIS yours", trailing: "\(all.count - left.count) of \(all.count)") {
                Tile(padding: 0) {
                    VStack(spacing: 0) {
                        ForEach(Array(left.prefix(3).enumerated()), id: \.element.id) { index, item in
                            if index > 0 { Hairline().padding(.leading, Metric.rowInset) }
                            Button { actions.tab(item.tab) } label: {
                                RowItem(glyph: item.glyph, title: item.title) { Chevron() }
                            }
                            .buttonStyle(RowPressStyle())
                        }
                    }
                }
            }
        }
    }

    // MARK: - Things to say

    private var phrases: some View {
        ScrollView(.horizontal) {
            LazyHStack(spacing: 10) {
                ForEach(TrySaying.all.prefix(5), id: \.self) { phrase in
                    QuoteCard(text: phrase)
                        .scrollTransition(axis: .horizontal) { content, phase in
                            content.scaleEffect(phase.isIdentity ? 1 : 0.94).opacity(phase.isIdentity ? 1 : 0.65)
                        }
                }
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.viewAligned)
        .contentMargins(.horizontal, Metric.margin, for: .scrollContent)
        .scrollIndicators(.hidden)
        .padding(.horizontal, -Metric.margin)
    }
}

/// Earliest possible wake, optional sunrise ramp, and latest ring on one shared capsule gradient.
private struct DawnWindow: View {
    let at: Date
    let minutes: Int
    var sunriseMinutes: Int?

    var body: some View {
        VStack(spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                Text(at.formatted(.dateTime.weekday(.wide).month(.abbreviated).day()))
                    .noctis(.small, .secondary)
                Spacer()
                Text(minutes == 0 ? "Exact ring" : "\(minutes) min wake window")
                    .noctis(.small, .secondary)
            }
            Capsule()
                .fill(LinearGradient(colors: Ink.sunriseColors, startPoint: .leading, endPoint: .trailing))
                .frame(height: 5)
                .overlay(alignment: .trailing) {
                    Circle().fill(Ink.lamp).frame(width: 14, height: 14)
                        .shadow(color: Ink.lamp.opacity(0.55), radius: 5)
                }
            HStack {
                if minutes > 0 {
                    Text(at.addingTimeInterval(-Double(minutes) * 60), style: .time)
                        .noctis(.headline, .secondary, tabular: true)
                }
                Spacer()
                Text(at, style: .time).noctis(.title, .primary, tabular: true)
            }
        }
        .accessibilityElement(children: .combine)
    }
}

private struct MorningRow: View {
    let glyph: GlyphData.Name
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            Glyph(name: glyph, size: 22, color: Ink.accent).frame(width: 22).padding(.top, 1)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).noctis(.headline).fixedSize(horizontal: false, vertical: true)
                Text(detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
    }
}

struct QuoteCard: View {
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Glyph(name: .quote, size: 18, color: Ink.accent)
            Text(text).noctis(.label).fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: 236, alignment: .topLeading)
        .frame(minHeight: 136, alignment: .topLeading)
        .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
        .accessibilityElement(children: .combine)
    }
}
