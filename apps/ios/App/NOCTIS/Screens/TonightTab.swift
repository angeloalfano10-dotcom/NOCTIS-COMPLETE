import SwiftUI
import NoctisCore

struct TonightTab: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.activePage) private var active
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var starting = false
    @State private var knock = TestKnock()
    @State private var showLab = false

    @Environment(\.preview) private var preview

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let now = adjustNow(tick.date)
            let state = presentation(now: now)
            let hour = Calendar.current.component(.hour, from: now)
            let next = model.nextDisplayedAlarm(at: now)
            let greeting = Words.greeting(at: now) + (model.name.isEmpty ? "" : ", " + model.name)
            // Under the big time: which day and how long until it rings, so the number can't be mistaken for the clock.
            let caption = next.map { item in
                let day = state.nextWakeDateText ?? StageWords.day(of: item.at, from: now)
                return day + " · rings " + StageWords.until(item.at.timeIntervalSince(now))
            } ?? noAlarmHeadline(for: state.kind)
            StagePage(title: "NOCTIS", mood: mood(state, now: now), active: active,
                      startSleep: state.primaryAction == .startSleep && !starting ? beginSleep : nil,
                      greeting: greeting, deadline: next?.at, caption: caption,
                      openDeadline: next.flatMap { item in
                          state.canEditAlarm && model.alarms != nil && model.reach == .online ? { actions.editAlarm(item.alarm) } : nil
                      }, knock: knockForTesting) {
                VStack(alignment: .leading, spacing: 14) {
                    if let next {
                        alarmLine(next, state: state)
                        if hour >= 12 { bedLine(before: next.at, now: now) }
                    }
                    skippedLine(now: now)
                    if let error = sleep.syncError { Notice(text: error, kind: .error).transition(.opacity) }
                    primaryAction(state, title: state.primaryAction == .startSleep ? "Start sleep" : state.primaryAction.title)
                        .padding(.horizontal, -12)
                    if model.linked {
                        Label(status(state), systemImage: statusIcon(state))
                            .font(.footnote.weight(.medium)).foregroundStyle(Brand.soft)
                            .contentTransition(.symbolEffect(.replace))
                            .frame(maxWidth: .infinity)
                    }
                }
                .padding(18)
                .animation(Pace.settle, value: state.kind)
                .stageGlass(RoundedRectangle(cornerRadius: 32, style: .continuous))
            } details: {
                if model.linked, let guide = state.deviceStartGuide { Text(guide).foregroundStyle(Brand.soft) }
                if (6..<12).contains(hour), let last = sleep.book.latest {
                    lastNight(last, now: now)
                }
                if hour >= 6 && (model.morning != nil || firstEventLine(now: now) != nil) {
                    LabeledSection("Tomorrow morning") {
                        if model.morning != nil { weatherRow }
                        if let event = firstEventLine(now: now) {
                            Label(event, systemImage: "calendar").lineLimit(2)
                        }
                    }
                    .padding(18)
                    .stageGlass(RoundedRectangle(cornerRadius: 26, style: .continuous))
                }
                if hour >= 12, state.primaryAction != .reviewLastNight, let last = sleep.book.latest { lastNight(last, now: now) }
            }
        }
        .sheet(isPresented: $showLab) { TestLabView() }
    }

    /// Testing mode's secret knock: three taps on the greeting, then three on NOCTIS. Only in TestFlight and Xcode
    /// builds, and only while no NOCTIS is paired (or the sample data is on), so a real night is never in the way.
    private func knockForTesting(_ what: StageKnock) {
        guard TestBuild.allowsSecretDemo, !model.linked || preview.isOn else { return }
        if knock.tap(what) {
            Haptics.success()
            showLab = true
        }
    }

    /// What rings and when it may start, with the two things to do about it.
    private func alarmLine(_ next: (alarm: DeviceAlarm, at: Date), state: TonightPresentation) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                alarmWords(next, state: state)
                Spacer(minLength: 4)
                skipButton(next.alarm, at: next.at, state: state)
                edit(next.alarm, state)
            }
            VStack(alignment: .leading, spacing: 8) {
                alarmWords(next, state: state)
                HStack(spacing: 8) {
                    skipButton(next.alarm, at: next.at, state: state)
                    edit(next.alarm, state)
                }
            }
        }
    }

    private func alarmWords(_ next: (alarm: DeviceAlarm, at: Date), state: TonightPresentation) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(next.alarm.toneDisplayName ?? "Alarm on NOCTIS").font(.headline).foregroundStyle(.white)
            Text(wakes(next, state: state)).font(.subheadline).foregroundStyle(Brand.soft)
        }
        .accessibilityElement(children: .combine)
    }

    /// Short enough to share its line with the two buttons.
    private func wakes(_ next: (alarm: DeviceAlarm, at: Date), state: TonightPresentation) -> String {
        guard state.wakeWindowText != nil, next.alarm.window > 0 else { return next.alarm.daysText }
        let from = next.at.addingTimeInterval(-Double(next.alarm.window) * 60)
        return "Wakes from \(from.formatted(date: .omitted, time: .shortened))"
    }

    @ViewBuilder private func skippedLine(now: Date) -> some View {
        if let skipped = model.alarms?.first(where: { $0.omit != nil }), let omit = skipped.omit,
           model.reach == .online && model.remote?.boardOffline != true {
            HStack(spacing: 8) {
                Label("\(AlarmSheet.time(skipped)) skipped \(DeviceAlarm.friendlyDateKey(omit, now: now))", systemImage: "forward.end.fill")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(Brand.dawn)
                Spacer(minLength: 4)
                SmallPill(title: "Undo") {
                    Task { if await model.undoSkipAlarm() { Haptics.success() } else { Haptics.warning() } }
                }
                .disabled(model.changingControl || model.isSavingAlarms)
            }
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        }
    }

    @ViewBuilder private func skipButton(_ alarm: DeviceAlarm, at ringAt: Date, state: TonightPresentation) -> some View {
        if state.canEditAlarm && !alarm.days.isEmpty && model.alarms != nil &&
           model.reach == .online && model.remote?.boardOffline != true && model.remote?.revision != nil {
            SmallPill(title: "Skip") {
                Task {
                    if await model.skipNextAlarm(alarm, at: ringAt) { Haptics.success() } else { Haptics.warning() }
                }
            }
            .disabled(model.changingControl || model.isSavingAlarms)
            .accessibilityLabel("Skip next alarm once")
        }
    }

    @ViewBuilder private func edit(_ alarm: DeviceAlarm, _ state: TonightPresentation) -> some View {
        if state.canEditAlarm && model.alarms != nil && model.reach == .online {
            SmallPill(title: "Edit") { actions.editAlarm(alarm) }
                .accessibilityLabel("Edit alarm")
        }
    }

    private func status(_ state: TonightPresentation) -> String {
        if preview.isOn { return "Preview · Sample data" }
        if model.isSavingAlarms { return "Waiting for NOCTIS" }
        if state.kind == .disconnected { return "Offline · " + (state.lastConfirmedText ?? "No confirmation yet") }
        if state.kind == .stale { return state.lastConfirmedText.map { "Out of date · " + $0 } ?? "Waiting for the clock to confirm" }
        return model.alarmsConfirmedAt == nil ? "Awaiting confirmation" : "Confirmed on NOCTIS"
    }

    private func statusIcon(_ state: TonightPresentation) -> String {
        if state.kind == .disconnected { return "wifi.slash" }
        if state.kind == .stale || model.isSavingAlarms || model.alarmsConfirmedAt == nil { return "clock" }
        return "checkmark.circle"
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
            nextAlarm: model.nextDisplayedAlarm(at: now),
            alarmsLoaded: model.alarms != nil,
            confirmedAt: model.alarmsConfirmedAt,
            hasPendingChanges: model.isSavingAlarms,
            latestNight: sleep.book.latest
        )
    }

    // MARK: - The sky's words

    /// NOCTIS's face follows the evening and the weather: it looks up at the time, squints in fog, is surprised by a storm.
    private func mood(_ presentation: TonightPresentation, now: Date) -> StageMood {
        switch presentation.kind {
        case .activeTracking: return .closed
        case .disconnected: return .sad
        case .stale: return .look(x: -0.6, y: 0.2)
        case .morning: return .happy
        case .noAlarm: return .open
        case .evening:
            if let next = sleep.nextAlarm, next.at.timeIntervalSince(now) < TonightPanel.sleepGoal { return .sleepy }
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
        return first.allDay ? first.title : "\(first.title) \(Self.clock(first.time))"
    }

    /// "08:30" from the calendar, the way the phone writes times ("8:30 AM").
    private static func clock(_ hhmm: String) -> String {
        let parts = hhmm.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
        else { return hhmm }
        return date.formatted(date: .omitted, time: .shortened)
    }

    private func beginSleep() {
        guard !starting, !sleep.isTracking else { return }
        starting = true
        Task {
            // NOCTIS jumps off its sill first; the night screen follows it up.
            if !reduceMotion {
                NoctisScene.shared.liftOff()
                Haptics.liftOff()
                // Space is built while NOCTIS winds up, so the night screen can take over without a pause.
                SpaceNight.prepare(season: NoctisStageView.season)
                try? await Task.sleep(for: .milliseconds(650))
            }
            await sleep.start()
            starting = false
            if sleep.syncError == nil { Haptics.success() } else { Haptics.warning() }
            if sleep.state == .idle { NoctisScene.shared.land() }
        }
    }

    // MARK: - The card's button

    @ViewBuilder
    private func primaryAction(_ presentation: TonightPresentation, title: String) -> some View {
        switch presentation.primaryAction {
        case .startSleep:
            StageButton(title: title, icon: "moon.zzz.fill", busy: starting) { beginSleep() }
        case .returnToSleepMode:
            StageButton(title: title) {
                if !sleep.isTracking { sleep.receiveBoardNight(model.remote) }
            }
        case .setAlarm:
            if (model.alarms?.count ?? 0) >= DeviceAlarm.limit {
                StageButton(title: "Manage alarms") { actions.tab(.device) }
            } else {
                StageButton(title: title) { actions.editAlarm(nil) }
            }
        case .refreshDevice:
            StageButton(title: title, busy: model.isRefreshing) { model.refresh(force: true) }
        case .linkDevice:
            StageButton(title: title) { actions.tab(.device) }
        case .reviewLastNight:
            // Sleep stays the big button in the morning too: a nap is a night like any other.
            StageButton(title: "Start sleep", icon: "moon.zzz.fill", busy: starting) { beginSleep() }
            Button("Review last night") { actions.tab(.sleep) }
                .font(.headline)
                .foregroundStyle(Brand.dawn)
                .frame(maxWidth: .infinity, minHeight: 44)
                .contentShape(Rectangle())
                .buttonStyle(PressStyle())
        }
    }

    private func noAlarmHeadline(for kind: TonightStateKind) -> String {
        switch kind {
        case .disconnected: return model.linked ? "NOCTIS is offline" : "NOCTIS isn’t linked"
        case .stale: return "Alarms not confirmed yet"
        case .noAlarm: return "No alarm yet. Sleeping in?"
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
                            Text(night.inBed > 0 ? roomSummary(night.inBed) + " in bed" : "No room readings")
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
        let goal = SleepGoal.shared.seconds
        let target = SleepStreak.meets(night.inBed, goal: goal) ? "Goal reached." : "\(sleepDuration(max(0, goal - night.inBed))) short of your goal."
        guard night.hasObservedData else { return target + " Tap for the details." }
        return SleepCoach.verdict(for: night, among: sleep.book.nights).title + " " + target
    }

    /// When to be in bed to reach the goal before this alarm, and keep the streak.
    @ViewBuilder private func bedLine(before alarm: Date, now: Date) -> some View {
        let streak = SleepStreak.build(nights: sleep.book.nights, goal: SleepGoal.shared.seconds, today: now)
        // The same bedtime the Sleep page's plan gives: the goal plus the person's usual time to settle.
        let bed = SleepCoach.bedtime(before: alarm, nights: sleep.book.nights, goal: streak.goal)
        let left = alarm.timeIntervalSince(now)
        if left > 0 && left < 20 * 3600 {
            let keep = streak.current > 0 ? " to keep your \(streak.current)-night streak" : " to start a streak"
            Label {
                Text(bed > now ? "In bed by \(bed.formatted(date: .omitted, time: .shortened))" + keep
                     : "Get to bed now and you can still make most of your goal.")
            } icon: {
                Image(systemName: streak.current > 0 ? "flame.fill" : "bed.double.fill")
            }
            .font(.subheadline.weight(.medium))
            .foregroundStyle(Brand.dawn)
        }
    }

    // MARK: - Tomorrow

    @ViewBuilder private var weatherRow: some View {
        if let m = model.morning, model.weatherState == .ready {
            MorningRow(glyph: .sun, condition: m.words, title: "\(m.tempAt7)° at 7:00 · \(m.words)", detail: Words.weatherDetail(m) + " · " + m.place)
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
                .buttonStyle(RowPressStyle())
            case .unavailable:
                HStack(alignment: .center, spacing: 8) {
                    MorningRow(glyph: .sun, title: "Forecast", detail: "Not available right now.")
                    SmallPill(title: "Try again") { model.refresh(force: true) }
                }
            }
        }
    }

}

private struct MorningRow: View {
    let glyph: GlyphData.Name
    var condition: String? = nil
    private var symbol: String {
        switch condition {
        case "Cloudy": return "cloud.fill"
        case "Partly cloudy", "Mostly clear": return "cloud.sun.fill"
        case "Rain", "Showers": return "cloud.rain.fill"
        case "Drizzle": return "cloud.drizzle.fill"
        case "Thunderstorms": return "cloud.bolt.rain.fill"
        case "Snow", "Snow showers": return "cloud.snow.fill"
        case "Fog": return "cloud.fog.fill"
        default: return "sun.max.fill"
        }
    }
    let title: String
    let detail: String

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if condition != nil {
                Image(systemName: symbol).symbolRenderingMode(.multicolor)
                    .font(.title2).frame(width: 28).accessibilityHidden(true)
            } else {
                Glyph(name: glyph, size: 22, color: Ink.accent).frame(width: 22).padding(.top, 1)
            }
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

extension AppModel {
    func nextDisplayedAlarm(at date: Date) -> (alarm: DeviceAlarm, at: Date)? {
        displayedAlarms.flatMap { DeviceAlarm.nextRing($0, after: date) }
    }
}
