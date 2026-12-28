import SwiftUI
import NoctisCore

/// Tonight: the time you wake up, large in the sky, NOCTIS in its lake under it, and one button. Pull the time to change it: the
/// sky goes to that hour with it, and NOCTIS shows the new time once it has it.
struct TonightTab: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions
    @Environment(\.activePage) private var active
    @Environment(\.preview) private var preview
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.tone") private var tone = 0

    @State private var grab = TimeGrab()
    /// The time just chosen, until NOCTIS has it.
    @State private var pending: Int?
    /// The alarm with that time, until it is on its way, and then while it is.
    @State private var unsent: DeviceAlarm?
    @State private var travelling: DeviceAlarm?
    /// The moment a new time waits in case the finger comes back. Only this wait is ever cancelled, never a save.
    @State private var waiting: Task<Void, Never>?
    @State private var sending: Task<Bool, Never>?
    @State private var problem: String?
    /// The night is about to begin: the words are gone and a star is on its way up.
    @State private var leaving = false
    @State private var starting = false
    @State private var desk = SleepDesk.shared
    @State private var knock = TestKnock()
    @State private var showLab = false

    private struct Shown: Equatable {
        var minutes: Int
        var faint: Double
        var active: Bool
    }

    var body: some View {
        TimelineView(.everyMinute) { tick in
            let now = adjustNow(tick.date)
            let state = presentation(now: now)
            let next = queuedNext(at: now) ?? model.nextDisplayedAlarm(at: now)
            let shown = shownTime(next, state: state, now: now)
            WorldPage(refresh: true) { height in
                page(height, state: state, next: next, now: now)
            }
            .onChange(of: shown, initial: true) { _, to in show(to) }
        }
        .overlay { if leaving { PoleStar() } }
        #if DEBUG
        .sheet(isPresented: $showLab) { TestLabView() }
        #endif
        .onChange(of: grab.minutes == nil) { _, free in
            // A finger back on the time: what was about to be sent waits for the new one.
            if !free { waiting?.cancel(); problem = nil }
        }
    }

    private func page(_ height: CGFloat, state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        let editable = (state.canEditAlarm && canSave) || canQueueOffline
        let minutes = grab.minutes ?? pending ?? next.map { $0.alarm.hour * 60 + $0.alarm.minute } ?? suggested
        return ZStack(alignment: .top) {
            NoctisTouch { on in if on { knocked(.noctis) } }
                .frame(height: Design.y(620) - Design.y(240))
                .padding(.top, Design.y(240))
            ClockWords(label: label(next, state: state), caption: caption(minutes, next: next, state: state, now: now))
                .allowsHitTesting(false)
            Color.clear
                .frame(width: 230, height: 44)
                .contentShape(Rectangle())
                .onTapGesture { knocked(.greeting) }
                .padding(.top, Design.y(165) - 88 * Design.scale)
                .accessibilityHidden(true)
            if editable {
                TimeHandle(grab: grab, minutes: minutes,
                           tapHint: canSave ? "Swipe up or down to change it. Double tap for more choices." : "Swipe up or down to queue a new wake time.",
                           choose: { choose($0, next: next?.alarm, now: now) },
                           tap: {
                               guard canSave else { return }
                               if let alarm = next?.alarm { actions.editAlarm(alarm) } else { actions.newAlarm(minutes / 60, minutes % 60) }
                           })
                    .padding(.top, Design.y(165) - TimeHandle.height / 2 * Design.scale)
            }
            VStack(spacing: 0) {
                Spacer(minLength: Design.y(596))
                dock(state, next: next, now: now)
                    .padding(.horizontal, Metric.margin)
                    .padding(.bottom, 14)
            }
            .frame(minHeight: height)
        }
        .underVeil()
        .opacity(leaving ? 0 : 1)
        .animation(.easeOut(duration: 0.4), value: leaving)
    }

    // MARK: The time

    private var canSave: Bool { model.alarms != nil && model.reach == .online && model.remote?.boardOffline != true && !starting }

    /// When NOCTIS is briefly offline after a confirmed session, wake-time edits queue locally with revision safety.
    private var canQueueOffline: Bool {
        model.linked && model.alarms != nil && model.outOfReach && !sleep.isTracking && model.remote?.tracking != true && !starting
    }

    private func queuedNext(at date: Date) -> (alarm: DeviceAlarm, at: Date)? {
        guard model.alarmsWaiting, let queued = model.local.pendingAlarms else { return nil }
        return DeviceAlarm.nextRing(queued, after: date)
    }

    /// A wake time to start from when there is none: their own usual one when it is known.
    private var suggested: Int { desk.insights.easyWakes().first { $0.sleep >= 420 }?.minutes ?? 7 * 60 }

    private func shownTime(_ next: (alarm: DeviceAlarm, at: Date)?, state: TonightPresentation, now: Date) -> Shown {
        if let pending { return Shown(minutes: pending, faint: 1, active: active) }
        if let next { return Shown(minutes: next.alarm.hour * 60 + next.alarm.minute, faint: 1, active: active) }
        if (state.canEditAlarm && canSave) || canQueueOffline { return Shown(minutes: suggested, faint: 0.42, active: active) }
        let c = Calendar.current.dateComponents([.hour, .minute], from: now)
        return Shown(minutes: (c.hour ?? 0) * 60 + (c.minute ?? 0), faint: 1, active: active)
    }

    private func show(_ to: Shown) {
        guard to.active, grab.minutes == nil else { return }
        World.shared.faint.target = to.faint
        World.shared.show(time: Double(to.minutes))
        grab.easy = Set(desk.insights.easyWakes().map(\.minutes))
    }

    private func label(_ next: (alarm: DeviceAlarm, at: Date)?, state: TonightPresentation) -> String {
        if next != nil { return (state.canEditAlarm || model.alarmsWaiting || canQueueOffline) ? "Wake up at" : "Last known alarm" }
        if grab.minutes != nil || pending != nil { return "Wake up at" }
        return ((state.canEditAlarm && canSave) || canQueueOffline) ? "No alarm set" : Words.greeting(at: adjustNow(Date()))
    }

    private func caption(_ minutes: Int, next: (alarm: DeviceAlarm, at: Date)?, state: TonightPresentation, now: Date) -> String {
        let moving = grab.minutes != nil || pending != nil
        guard next != nil || moving else {
            if state.canEditAlarm && canSave { return "Pull the time to set one" }
            if canQueueOffline { return "Pull the time to queue one" }
            return model.linked ? "NOCTIS is offline" : "NOCTIS isn’t linked yet"
        }
        var at = next?.at ?? now
        if moving, let time = Calendar.current.nextDate(after: now, matching: DateComponents(hour: minutes / 60, minute: minutes % 60),
                                                        matchingPolicy: .nextTime) {
            // A weekday alarm moved on a Saturday still rings on Monday.
            at = time
            if var alarm = next?.alarm {
                alarm.hour = minutes / 60
                alarm.minute = minutes % 60
                at = alarm.next(after: now) ?? time
            }
        }
        let left = at.timeIntervalSince(now), hour = Calendar.current.component(.hour, from: now)
        if left < 18 * 3600, hour >= 17 || hour < 4, let bed = desk.insights.usualBedtime() {
            // From the usual bedtime, or from now when that has passed, less the time it takes them to fall asleep.
            let midnight = Calendar.current.startOfDay(for: hour < 4 ? now.addingTimeInterval(-86_400) : now)
            let start = max(now, midnight.addingTimeInterval(Double(bed) * 60)).addingTimeInterval(desk.insights.latency * 60)
            let asleep = at.timeIntervalSince(start)
            if asleep > 3600 { return "About \(sleepDuration((asleep / 300).rounded() * 300)) of sleep" }
        }
        return StageWords.day(of: at, from: now) + " · rings " + StageWords.until(left)
    }

    /// A time was let go of: send it, unless the finger comes back within a moment.
    private func choose(_ minutes: Int, next: DeviceAlarm?, now: Date) {
        // A time chosen just before this one, and not confirmed yet, belongs to the same alarm.
        let latest = [unsent, travelling].compactMap { $0 }.first { next == nil || $0.id == next?.id }
        var alarm = latest ?? next ?? DeviceAlarm(days: [], window: preview.isOn ? 30 : window, zone: model.remote?.boardZone, tone: tone)
        alarm.hour = minutes / 60
        alarm.minute = minutes % 60
        alarm = alarm.movedOn(after: now)
        problem = nil
        waiting?.cancel()
        guard next == nil || alarm != next || travelling != nil else {
            unsent = nil
            pending = nil
            World.shared.comeBack()
            return
        }
        unsent = alarm
        pending = minutes
        World.shared.show(time: Double(minutes))
        World.shared.visit(minutes)
        waiting = Task {
            try? await Task.sleep(for: .milliseconds(550))
            guard !Task.isCancelled else { return }
            if await sendNewest() { try? await Task.sleep(for: .seconds(1.9)) }
            guard !Task.isCancelled, grab.minutes == nil, unsent == nil, sending == nil else { return }
            pending = nil
            World.shared.comeBack()
        }
    }

    /// Sends the time chosen last. One already on its way arrives first, so NOCTIS always ends with the newest. False when NOCTIS
    /// didn't take it; the reason is then on the page.
    private func sendNewest() async -> Bool {
        var taken = true
        while let sending { taken = await sending.value }
        guard let wanted = unsent else { return taken }
        unsent = nil
        if canQueueOffline {
            var next = model.local.pendingAlarms ?? model.alarms ?? []
            if let i = next.firstIndex(where: { $0.id == wanted.id }) {
                next[i] = wanted
            } else {
                guard next.count < DeviceAlarm.limit else {
                    problem = "All \(DeviceAlarm.limit) alarm slots on NOCTIS are full."
                    Haptics.warning()
                    return false
                }
                next.append(wanted)
            }
            next.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
            if model.queueAlarmsOffline(next) {
                Haptics.selection()
                return true
            }
            problem = Say.noAnswer
            Haptics.warning()
            return false
        }
        travelling = wanted
        let work = Task { () -> Bool in
            defer { travelling = nil; sending = nil }
            switch await AlarmCoordinator.commit(.save(wanted), on: model) {
            case .saved:
                return true
            case .conflict(_, _, let message), .failed(let message, _):
                problem = message
                return false
            }
        }
        sending = work
        return await work.value
    }

    // MARK: Under NOCTIS

    @ViewBuilder private func dock(_ state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        VStack(spacing: 12) {
            if let error = problem ?? sleep.syncError {
                Notice(text: error, kind: .error)
                    .padding(14)
                    .stageGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .transition(.opacity)
            }
            if model.alarmsWaiting {
                Label("Waiting to sync to NOCTIS", systemImage: "clock.arrow.circlepath")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(Brand.dawn)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .stageGlass(Capsule())
                    .transition(.opacity)
            }
            if let guide = state.deviceStartGuide, model.linked, state.kind == .disconnected {
                Text(guide).noctis(.small, .nightSecondary).multilineTextAlignment(.center).fixedSize(horizontal: false, vertical: true)
            }
            card(state, next: next, now: now)
            mainButton(state)
            VStack(spacing: 4) {
                // The card above already says it while "Ready for tonight" is up.
                if model.linked && !preview.isOn && !model.alarmsWaiting && (readiness(next, now: now) == nil || model.isSavingAlarms) {
                    Label(status(state, next: next?.alarm), systemImage: statusIcon(state))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(Brand.soft)
                        .contentTransition(.symbolEffect(.replace))
                        .multilineTextAlignment(.center)
                }
                SampleBanner(inline: true)
            }
        }
        .animation(Pace.settle, value: state.kind)
        .animation(Pace.settle, value: problem)
        .animation(Pace.settle, value: model.alarms)
        .animation(Pace.settle, value: model.alarmsWaiting)
    }

    /// One thing worth knowing now, never two: what was skipped, how last night went, or a better time to wake.
    @ViewBuilder private func card(_ state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        let hour = Calendar.current.component(.hour, from: now)
        if let skipped = model.alarms?.first(where: { $0.omit != nil && $0.on }), let omit = skipped.omit, canSave {
            NightCard(title: "\(AlarmSheet.time(skipped)) skipped", detail: DeviceAlarm.friendlyDateKey(omit, now: now, calendar: skipped.resolvedCalendar())) {
                SmallPill(title: "Undo") {
                    Task { if await model.undoSkipAlarm() { Haptics.success() } else { Haptics.warning() } }
                }
                .disabled(model.changingControl || model.isSavingAlarms)
            }
        } else if (4..<13).contains(hour), let last = desk.insights.last, now.timeIntervalSince(last.night.end) < 14 * 3600 {
            Button { actions.tab(.sleep) } label: {
                NightCard(title: last.estimate.isReadable ? "You slept about \(sleepDuration(last.estimate.asleep * 60))" : "Last night is ready",
                          detail: desk.insights.reading(of: last).headline) { Chevron() }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityHint("Opens the Sleep page")
        } else if let next, let ready = readiness(next, now: now) {
            readyCard(ready, next: next, now: now)
        } else if hour >= 17 || hour < 4, let next, next.at.timeIntervalSince(now) < 18 * 3600 {
            idea(next, now: now)
        }
    }

    private func readiness(_ next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> TonightReadiness? {
        TonightReadiness.build(
            now: now,
            linked: model.linked,
            reach: model.reach,
            boardOffline: model.remote?.boardOffline == true,
            isTracking: sleep.isTracking || model.remote?.tracking == true,
            nextRing: next?.at,
            confirmedAt: model.alarmsConfirmedAt,
            unsentChanges: model.isSavingAlarms || model.local.pendingAlarms != nil || pending != nil
        )
    }

    /// Before bed: whether NOCTIS really has the alarm, with the better wake time or tomorrow's first event under it.
    private func readyCard(_ ready: TonightReadiness, next: (alarm: DeviceAlarm, at: Date), now: Date) -> some View {
        let minutes = next.alarm.hour * 60 + next.alarm.minute
        let easier = desk.insights.easierWake(before: minutes).flatMap { abs($0 - minutes) >= 5 ? $0 : nil }
        return VStack(alignment: .leading, spacing: 8) {
            Text(ready.ready ? "Ready for \(AlarmFace.clock(minutes: minutes))" : "Check before you sleep")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.white)
            ForEach(ready.rows, id: \.text) { row in
                Label {
                    Text(row.text).foregroundStyle(.white)
                } icon: {
                    Image(systemName: row.ok ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(row.ok ? Color.green : Color.orange)
                }
                .font(.footnote.weight(.medium))
            }
            // One line only: the card must leave Start sleep clear of the tab bar.
            if let easier, canSave, grab.minutes == nil, pending == nil {
                Button {
                    Haptics.selection()
                    choose(easier, next: next.alarm, now: now)
                } label: {
                    HStack(spacing: 8) {
                        Label("\(AlarmFace.clock(minutes: easier)) may be an easier wake-up", systemImage: "moon.zzz.fill")
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                        Spacer(minLength: 8)
                        Text("Set").fontWeight(.bold).foregroundStyle(.white)
                    }
                    .font(.footnote.weight(.medium))
                    .contentShape(Rectangle().inset(by: -10))
                }
                .buttonStyle(PressStyle(scale: 0.98))
                .accessibilityLabel("Wake me at \(AlarmFace.clock(minutes: easier))")
            } else if let event = event(now) {
                Label("First up: " + event, systemImage: "calendar")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(1)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .stageGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    @ViewBuilder private func idea(_ next: (alarm: DeviceAlarm, at: Date), now: Date) -> some View {
        let minutes = next.alarm.hour * 60 + next.alarm.minute
        let easier = desk.insights.easierWake(before: minutes).flatMap { abs($0 - minutes) >= 5 ? $0 : nil }
        if let easier, canSave, grab.minutes == nil, pending == nil {
            NightCard(title: event(now) ?? "Another time to try",
                      detail: "\(AlarmFace.clock(minutes: easier)) may fall between two sleep cycles") {
                SmallPill(title: "Set", prominent: true) {
                    Haptics.selection()
                    choose(easier, next: next.alarm, now: now)
                }
                .accessibilityLabel("Wake me at \(AlarmFace.clock(minutes: easier))")
            }
            .transition(.scale(scale: 0.96).combined(with: .opacity))
        } else if let event = event(now) {
            NightCard(title: event, detail: Words.isPastMidnight(now) ? "First thing this morning" : "First thing tomorrow") { EmptyView() }
        }
    }

    private func event(_ now: Date) -> String? {
        guard let events = model.events, let first = Words.firstEvent(on: Words.comingMorningKey(from: now), in: events) else { return nil }
        let parts = first.time.split(separator: ":").compactMap { Int($0) }
        guard !first.allDay, parts.count == 2 else { return first.title }
        return "\(first.title) at \(AlarmFace.clock(minutes: parts[0] * 60 + parts[1]))"
    }

    @ViewBuilder private func mainButton(_ state: TonightPresentation) -> some View {
        switch state.primaryAction {
        case .startSleep, .reviewLastNight:
            StageButton(title: "Start sleep", busy: starting && !leaving) { beginSleep() }
        case .returnToSleepMode:
            StageButton(title: state.primaryAction.title) {
                if !sleep.isTracking { sleep.receiveBoardNight(model.remote, asked: true) }
            }
        case .setAlarm:
            if (model.alarms?.count ?? 0) >= DeviceAlarm.limit {
                StageButton(title: "Manage alarms") { actions.tab(.device) }
            } else {
                StageButton(title: state.primaryAction.title) { actions.newAlarm(suggested / 60, suggested % 60) }
            }
        case .refreshDevice:
            StageButton(title: state.primaryAction.title, busy: model.isRefreshing) { model.refresh(force: true) }
        case .linkDevice:
            StageButton(title: state.primaryAction.title) { actions.tab(.device) }
        }
    }

    private func status(_ state: TonightPresentation, next: DeviceAlarm?) -> String {
        if model.isSavingAlarms { return "Waiting for NOCTIS" }
        if model.alarmsWaiting { return "Waiting to sync to NOCTIS" }
        if state.kind == .disconnected { return "Offline · " + (state.lastConfirmedText ?? "No confirmation yet") }
        if state.kind == .stale { return state.lastConfirmedText.map { "Out of date · " + $0 } ?? "Waiting for the clock to confirm" }
        if model.alarmsConfirmedAt == nil { return "Awaiting confirmation" }
        return next.map { $0.days.isEmpty ? "Set on NOCTIS, once" : "Set on NOCTIS, \($0.daysText.lowercased())" } ?? "NOCTIS is ready"
    }

    private func statusIcon(_ state: TonightPresentation) -> String {
        if state.kind == .disconnected { return "wifi.slash" }
        if state.kind == .stale || model.isSavingAlarms || model.alarmsWaiting || model.alarmsConfirmedAt == nil { return "clock" }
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

    // MARK: Into the night

    /// The words go, the lamp goes down, a star leaves the button for the middle of the sky, and the night is there.
    private func beginSleep() {
        guard !starting, !sleep.isTracking else { return }
        starting = true
        waiting?.cancel()
        Task {
            // A time chosen a moment ago goes to NOCTIS first. The night never starts with the old one while the page shows the new.
            let taken = await sendNewest()
            if pending != nil {
                pending = nil
                World.shared.comeBack()
            }
            guard taken else {
                starting = false
                return
            }
            if !reduceMotion && !World.shared.still {
                leaving = true
                World.shared.house.target = 0
                World.shared.face.act(.yawn)
                Haptics.liftOff()
                try? await Task.sleep(for: .milliseconds(620))
            }
            await sleep.start()
            if sleep.state == .idle {
                World.shared.house.target = 1
                Haptics.warning()
            } else if leaving {
                try? await Task.sleep(for: .milliseconds(700))
            }
            leaving = false
            starting = false
        }
    }

    /// Testing mode's secret knock: three taps on the words over the time, then three on NOCTIS. Only in Xcode
    /// builds, and only while no NOCTIS is paired (or the sample data is on), so a real night is never in the way.
    private func knocked(_ what: StageKnock) {
        guard TestBuild.allowsSecretDemo, !model.linked || preview.isOn else { return }
        if knock.tap(what) {
            Haptics.success()
            showLab = true
        }
    }
}

/// The star the sky turns round, on its way from the button to its place.
private struct PoleStar: View {
    @State private var up = false
    @State private var gone = false

    var body: some View {
        GeometryReader { geo in
            Circle()
                .fill(.white)
                .frame(width: 10, height: 10)
                .shadow(color: .white.opacity(0.9), radius: 12)
                .scaleEffect(gone ? 0.2 : up ? 0.55 : 1.5)
                .opacity(gone ? 0 : 1)
                .position(x: geo.size.width / 2, y: up ? Design.y(236) : geo.size.height - 120)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .onAppear {
            withAnimation(.timingCurve(0.5, 0, 0.1, 1, duration: 1.0)) { up = true }
            withAnimation(.easeOut(duration: 0.4).delay(0.9)) { gone = true }
        }
    }
}

/// A line of glass with one fact and at most one thing to do.
struct NightCard<Trailing: View>: View {
    let title: String
    let detail: String
    @ViewBuilder let trailing: () -> Trailing

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                Text(detail).font(.footnote).foregroundStyle(.white.opacity(0.78))
            }
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            trailing()
        }
        .padding(.leading, 18)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 62)
        .stageGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

extension AppModel {
    func nextDisplayedAlarm(at date: Date) -> (alarm: DeviceAlarm, at: Date)? {
        displayedAlarms.flatMap { DeviceAlarm.nextRing($0, after: date) }
    }
}
