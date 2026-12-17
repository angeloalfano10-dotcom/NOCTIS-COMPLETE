import SwiftUI
import NoctisCore

/// Tonight: the next wake time in Sora across the sky, NOCTIS in front of it, and one card with what matters tonight and the
/// one thing to do. Below: last night, tomorrow morning, the steps left to make NOCTIS yours, and things to say to it.
struct TonightTab: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(StageState.self) private var stage
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.activePage) private var active
    @State private var starting = false
    /// The night whose good-morning card was put away with Done.
    @AppStorage("noctis.morningDone") private var morningDone = ""

    var body: some View {
        let now = adjustNow(Date())
        let presentation = presentation(now: now)
        let next = sleep.nextAlarm
        let latest = sleep.book.latest
        let ended = latest.flatMap { night in
            night.id.uuidString == morningDone ? nil : TonightPanel.LastNight(slept: night.asleep, woke: night.end)
        }
        let sky = stage.look(at: Date(), adjust: adjustNow)
        let panel = TonightPanel.build(presentation: presentation, now: now, alarmAt: next?.at, firstEvent: firstEventLine(now: now),
                                       nextUp: nextUpLine(now: now), name: model.local.ai.nickname, lastNight: ended,
                                       lowSun: sky.phase == .golden, weather: model.current, linked: model.linked,
                                       time: { $0.formatted(date: .omitted, time: .shortened) })

        StagePage(
            numerals: { Numerals.time(next?.at ?? $0) },
            caption: { caption(at: $0, presentation: presentation) },
            numeralsLabel: { numeralsLabel(at: $0) },
            numeralsAction: presentation.canEditAlarm ? { actions.editAlarm(next?.alarm) } : nil,
            numeralsHint: "Changes the wake time",
            mood: mood(presentation, now: now),
            active: active
        ) {
            StagePanel(panel.strong, soft: panel.soft) {
                ForEach(panel.rows, id: \.label) { PanelRow(label: $0.label, value: $0.value) }
                switch panel.does {
                case .primary:
                    primaryAction(presentation, title: panel.button)
                case .changeWakeTime:
                    StageButton(title: panel.button) { actions.editAlarm(next?.alarm) }
                case .done:
                    StageButton(title: panel.button) {
                        withAnimation(Pace.state) { morningDone = latest?.id.uuidString ?? "" }
                    }
                }
            }
        } details: {
            wakeDetails(presentation)
            if let last = sleep.book.latest { lastNight(last, now: now) }
            LabeledSection("Tomorrow morning") { morningCard(now: now) }
            checklist
            LabeledSection("Try saying", detail: "Hold to ask NOCTIS, then say one of these.") { phrases }
        }
    }

    private func presentation(now: Date) -> TonightPresentation {
        TonightPresentation.build(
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
    }

    // MARK: - The sky's words

    private func caption(at now: Date, presentation: TonightPresentation) -> String {
        if presentation.kind == .activeTracking, let started = sleep.started ?? model.remote?.night {
            return "Asleep since \(started.formatted(date: .omitted, time: .shortened))"
        }
        // With no alarm the numbers are the clock, so the line above is the date; the card says why there's no alarm.
        guard let next = sleep.nextAlarm else {
            return now.formatted(.dateTime.weekday(.wide).month(.wide).day())
        }
        return "Next alarm · \(StageWords.day(of: next.at, from: now)) · \(StageWords.until(next.at.timeIntervalSince(now)))"
    }

    private func numeralsLabel(at now: Date) -> String {
        guard let next = sleep.nextAlarm else { return "No alarm set. It is \(now.formatted(date: .omitted, time: .shortened))" }
        return "Next alarm \(StageWords.day(of: next.at, from: now)) at \(next.at.formatted(date: .omitted, time: .shortened)), \(StageWords.until(next.at.timeIntervalSince(now)))"
    }

    /// NOCTIS's face follows the evening and the weather: it looks up at the time, squints in fog, is surprised by a storm.
    private func mood(_ presentation: TonightPresentation, now: Date) -> StageMood {
        switch presentation.kind {
        case .activeTracking: return .closed
        case .disconnected: return .sad
        case .stale: return .look(x: -0.6, y: 0.2)
        case .noAlarm: return .open
        case .morning, .evening:
            // The mockup's faces: happy on waking and in the golden hour, surprised by a storm, sleepy near bedtime and
            // in fog, looking up at the rain, open otherwise.
            if presentation.kind == .morning, let night = sleep.book.latest, night.id.uuidString != morningDone,
               now.timeIntervalSince(night.end) < TonightPanel.morningCard { return .happy }
            if model.current?.condition == .storm { return .surprised }
            let hour = Calendar.current.component(.hour, from: now)
            if let next = sleep.nextAlarm, next.at.timeIntervalSince(now) < TonightPanel.sleepGoal, hour >= 17 || hour < 5 {
                return .sleepy
            }
            if model.current?.condition != .cloudy, stage.look(at: Date(), adjust: adjustNow).phase == .golden { return .happy }
            switch model.current?.condition {
            case .storm: return .surprised
            case .snow: return .happy
            case .fog: return .sleepy
            case .rain: return .look(x: 0.2, y: 1)
            default: return .look(x: 0, y: 0.8)
            }
        }
    }

    private func firstEventLine(now: Date) -> String? {
        guard let events = model.events, let first = Words.firstEvent(on: Words.tomorrowKey(from: now), in: events) else { return nil }
        return first.allDay ? first.title : "\(first.title) · \(Self.clock(first.time))"
    }

    /// Today's next timed plan: "Football · 5:30 PM", and "Football at 5:30." for the headline.
    private func nextUpLine(now: Date) -> (line: String, short: String)? {
        guard let events = model.events else { return nil }
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: now) ?? now
        let today = Words.tomorrowKey(from: yesterday)
        let next = events
            .filter { $0.date == today && !$0.allDay }
            .compactMap { event -> (CalendarEvent, Date)? in
                let parts = event.time.split(separator: ":").compactMap { Int($0) }
                guard parts.count == 2,
                      let at = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: now), at > now
                else { return nil }
                return (event, at)
            }
            .min { $0.1 < $1.1 }
        guard let next else { return nil }
        let (event, at) = next
        // "5:30", never "05:30".
        var short = at.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted)).minute())
        if short.count > 4, short.hasPrefix("0") { short.removeFirst() }
        return ("\(event.title) · \(at.formatted(date: .omitted, time: .shortened))", "\(event.title) at \(short).")
    }

    /// "08:30" from the calendar, the way the phone writes times ("8:30 AM").
    private static func clock(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
        else { return hhmm }
        return date.formatted(date: .omitted, time: .shortened)
    }

    // MARK: - The card's button

    @ViewBuilder
    private func primaryAction(_ presentation: TonightPresentation, title: String) -> some View {
        switch presentation.primaryAction {
        case .startSleep:
            StageButton(title: title, busy: starting) {
                starting = true
                Task {
                    await sleep.start()
                    starting = false
                    if sleep.syncError == nil { Haptics.success() } else { Haptics.warning() }
                }
            }
        case .returnToSleepMode:
            StageButton(title: title) {
                if !sleep.isTracking { sleep.receiveBoardNight(model.remote) }
            }
        case .setAlarm:
            StageButton(title: title) { actions.editAlarm(nil) }
        case .refreshDevice:
            StageButton(title: title, busy: model.isRefreshing) { model.refresh(force: true) }
        case .linkDevice:
            StageButton(title: title) { actions.tab(.device) }
        case .reviewLastNight:
            StageButton(title: title) { actions.tab(.sleep) }
        }
    }

    // MARK: - The wake time, in full

    private func wakeDetails(_ presentation: TonightPresentation) -> some View {
        LabeledSection("Next wake", detail: presentation.statusSummary) {
            Tile {
                VStack(alignment: .leading, spacing: 14) {
                    if let next = sleep.nextAlarm {
                        HStack(alignment: .firstTextBaseline) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(next.at, style: .time)
                                    .font(.sora(40, .light, relativeTo: .largeTitle))
                                    .monospacedDigit()
                                    .foregroundStyle(Ink.primary)
                                Text(presentation.nextWakeDateText ?? next.at.formatted(.dateTime.weekday(.wide).month().day()))
                                    .noctis(.small, .secondary)
                            }
                            Spacer(minLength: 8)
                            if let windowText = presentation.wakeWindowText {
                                Text(windowText).noctis(.small, .secondary).multilineTextAlignment(.trailing)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(presentation.accessibilityOverview)
                    } else {
                        Text(noAlarmHeadline(for: presentation.kind)).noctis(.headline)
                    }
                    if let guide = presentation.deviceStartGuide { Notice(text: guide, kind: .info) }
                    if let error = sleep.syncError { Notice(text: error, kind: .error) }
                    HStack(spacing: 10) {
                        if presentation.canEditAlarm {
                            SmallPill(title: sleep.nextAlarm == nil ? "Set an alarm" : "Change wake time") {
                                actions.editAlarm(sleep.nextAlarm?.alarm)
                            }
                        }
                        if model.linked && presentation.primaryAction != .refreshDevice {
                            SmallPill(title: "Refresh") { model.refresh(force: true) }
                        }
                    }
                    if let confirmedText = presentation.lastConfirmedText {
                        HStack(spacing: 6) {
                            Image(systemName: presentation.kind == .disconnected ? "wifi.slash" : "checkmark.circle.fill")
                                .font(.footnote)
                                .foregroundStyle(Ink.secondary)
                                .accessibilityHidden(true)
                            Text(confirmedText).noctis(.footnote, .secondary, tabular: true)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    if model.hasPendingChanges { PendingNote() }
                }
            }
        }
    }

    private func noAlarmHeadline(for kind: TonightStateKind) -> String {
        switch kind {
        case .disconnected: return model.linked ? "NOCTIS is offline" : "NOCTIS isn’t linked"
        case .stale: return "Alarms not confirmed yet"
        case .noAlarm: return "No alarm set"
        default: return "No wake time set"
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
