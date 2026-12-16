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
    @Environment(\.preview) private var preview
    @AppStorage("offhours.goalMinutes") private var savedGoal = 480
    @State private var sampleGoal = 480
    private var goal: Int { preview.isOn ? sampleGoal : savedGoal }
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var showGoal = false
    @State private var showPlans = false
    @State private var showAlarms = false

    var body: some View {
        TimelineView(.everyMinute) { tick in
            dashboard(now: adjustNow(tick.date))
        }
    }

    private func dashboard(now: Date) -> some View {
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

        return TabPage(title: "Tonight") {
            VStack(alignment: .leading, spacing: 14) {
                DeviceView(mood: presentation.eyeMood, bloom: 0.45)
                    .frame(width: 188)
                    .frame(maxWidth: .infinity)
                    .accessibilityHint("Tap to make NOCTIS hop")
                wakeSummary(presentation)
                if model.hasPendingChanges { PendingNote() }
                if let guide = presentation.deviceStartGuide { Notice(text: guide, kind: .info) }
                if let error = sleep.syncError { Notice(text: error, kind: .error) }
                VStack(spacing: 0) {
                    Hairline()
                    planRow(now: now).padding(.vertical, 12)
                    if let next = sleep.nextAlarm {
                        Hairline()
                        Button { showGoal = true } label: {
                            HStack {
                                MorningRow(glyph: .moon, title: "Bedtime for \(goalLabel(goal))",
                                           detail: bedtime(next.at, goal: goal).formatted(.dateTime.weekday().hour().minute()))
                                Chevron()
                            }
                            .padding(.vertical, 12)
                        }
                        .buttonStyle(RowPressStyle())
                    }
                    if model.linked {
                        Hairline()
                        Button { showAlarms = true } label: {
                            HStack {
                                Text("All alarms").noctis(.label)
                                Spacer()
                                if let alarms = model.alarms {
                                    Text("\(alarms.filter { $0.on }.count) on").noctis(.small, .secondary)
                                }
                                Chevron()
                            }
                            .frame(minHeight: 52)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(RowPressStyle())
                    }
                    Hairline()
                }
                HStack {
                    StatusLine()
                    Spacer()
                    if let confirmed = presentation.lastConfirmedText {
                        Text(confirmed).noctis(.footnote, .secondary, tabular: true)
                    }
                }
            }
            LabeledSection("Tomorrow’s forecast") { weatherRow }
            if let last = sleep.book.latest { lastNight(last, now: now) }
            checklist
            LabeledSection("Try saying") { phrases }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            primaryActionButton(for: presentation)
                .padding(.horizontal, Metric.margin)
                .padding(.vertical, 10)
                .background(.regularMaterial)
        }
        .sheet(isPresented: $showAlarms) {
            SheetPage(title: "On NOCTIS", onClose: { showAlarms = false }) { AlarmsSection() }
        }
        .sheet(isPresented: $showGoal) {
            if let next = sleep.nextAlarm {
                GoalSheet(wake: next.at, goal: preview.isOn ? $sampleGoal : $savedGoal)
            } else {
                Text("No upcoming alarm").presentationDetents([.medium])
            }
        }
        .sheet(isPresented: $showPlans) {
            SheetPage(title: "Tomorrow", onClose: { showPlans = false }) {
                let key = Words.tomorrowKey(from: now)
                let plans = (model.events ?? []).filter { $0.date == key }.sorted { $0.start < $1.start }
                ForEach(Array(plans.enumerated()), id: \.offset) { _, event in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(event.time).noctis(.small, .accent, tabular: true)
                        Text(event.title).noctis(.title)
                        Hairline().padding(.top, 10)
                    }
                }
                if plans.isEmpty { Text("No events available.").noctis(.body, .secondary) }
            }
        }
    }

    private func wakeSummary(_ presentation: TonightPresentation) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 4) {
                if let time = presentation.nextWakeTimeText {
                    Text("Wake at \(time)").noctis(.display, .primary, tabular: true)
                        .contentTransition(.numericText())
                        .animation(reduced ? nil : Pace.page, value: time)
                    if let date = presentation.nextWakeDateText {
                        Text(date).noctis(.headline, .secondary)
                    }
                    if let window = presentation.wakeWindowText {
                        Text(window).noctis(.small, .secondary)
                    }
                } else {
                    Text(noAlarmHeadline(for: presentation.kind)).noctis(.hero)
                }
                if presentation.kind != .evening || presentation.primaryAction == .refreshDevice {
                    Text(presentation.statusSummary).noctis(.small, .secondary)
                }
            }
            .accessibilityElement(children: .combine)
            .accessibilityLabel(presentation.accessibilityOverview)
            if presentation.canEditAlarm, let next = sleep.nextAlarm {
                Button("Change wake time") { actions.editAlarm(next.alarm) }
                    .foregroundStyle(Ink.accent)
                    .frame(minHeight: 44)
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
                Button { showPlans = true } label: {
                    HStack {
                        MorningRow(glyph: .calendar, title: "First tomorrow", detail: "\(first.title) · \(first.time)")
                        Chevron()
                    }
                }
                .buttonStyle(RowPressStyle())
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


func bedtime(_ wake: Date, goal: Int) -> Date {
    wake.addingTimeInterval(-TimeInterval(goal) * 60)
}

func goalLabel(_ minutes: Int) -> String {
    minutes % 60 == 0 ? "\(minutes / 60) h" : "\(minutes / 60) h 30 min"
}

private struct GoalSheet: View {
    let wake: Date
    @Binding var goal: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    Text("How long would you like to sleep?").noctis(.headline)
                    Picker("Sleep goal", selection: $goal) {
                        ForEach(8...24, id: \.self) { halfHours in
                            Text(goalLabel(halfHours * 30)).tag(halfHours * 30)
                        }
                    }
                    .pickerStyle(.wheel)
                    Hairline()
                    Text("Go to bed by").noctis(.small, .secondary)
                    Text(bedtime(wake, goal: goal).formatted(.dateTime.weekday().hour().minute()))
                        .noctis(.big, .primary, tabular: true)
                        .contentTransition(.numericText())
                        .animation(reduced ? nil : Pace.state, value: goal)
                    Footnote("Based on the scheduled alarm. An early wake can shorten this time. This goal stays on your iPhone.")
                }
                .padding(Metric.margin)
            }
            .navigationTitle("Bedtime")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("Done") { dismiss() } }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
