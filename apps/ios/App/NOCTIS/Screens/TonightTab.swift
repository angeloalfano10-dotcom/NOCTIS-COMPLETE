import SwiftUI
import NoctisCore

/// Tonight: the time you wake up, large in the sky, NOCTIS in its lake under it, and one button. Pull the time to change it: the
/// sky goes to that hour with it, and NOCTIS shows the new time once it has it. An alarm that repeats asks first whether the new
/// time is for one morning or for every week.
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
    /// The alarm that didn't reach NOCTIS, to send again, and when NOCTIS had last answered then.
    @State private var failed: DeviceAlarm?
    @State private var failedAt: Date?
    @State private var dismissed: String?
    /// A new time for a repeating alarm. Nothing is sent until they say which mornings it is for.
    @State private var choice: Choice?
    /// What was just changed, so it can be taken back.
    @State private var changed: Changed?
    @State private var applying = false
    @State private var dockHeight: CGFloat = 200
    /// The night is about to begin: the words are gone and a star is on its way up.
    @State private var leaving = false
    @State private var starting = false
    @State private var desk = SleepDesk.shared
    @State private var knock = TestKnock()
    @State private var showLab = false

    private struct Choice: Equatable {
        var alarm: DeviceAlarm
        var minutes: Int
    }

    private enum Undo: Equatable {
        case added(String)
        case changed(DeviceAlarm)
        case justOnce(extra: String, usual: DeviceAlarm)
    }

    private struct Changed: Equatable {
        let title: String
        let detail: String
        let undo: Undo
    }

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
            if !free { waiting?.cancel(); problem = nil; changed = nil }
        }
        // NOCTIS answered since the error: what it said then is old news.
        .onChange(of: model.alarmsConfirmedAt) { _, at in
            guard at != failedAt else { return }
            problem = nil
            failed = nil
            dismissed = sleep.syncError
        }
        .onChange(of: model.alarms) { _, list in
            if let choice, !applying, list?.contains(where: { $0.id == choice.alarm.id }) != true { keepUsual() }
        }
        .task(id: changed) {
            guard changed != nil else { return }
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { changed = nil }
        }
    }

    private func page(_ height: CGFloat, state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        let editable = (state.canEditAlarm && canSave) || canQueueOffline
        let minutes = grab.minutes ?? pending ?? next.map { $0.alarm.hour * 60 + $0.alarm.minute } ?? suggested
        return ZStack(alignment: .top) {
            NoctisTouch { on in if on { knocked(.noctis) } }
                .frame(height: Design.y(620) - Design.y(240))
                .padding(.top, Design.y(240))
            shortcuts
                .padding(.top, Design.y(165) + 96 * Design.scale)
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
                // On a short phone, or with a tall card, the dock comes up so the button is never under the tab bar.
                Spacer(minLength: max(Design.y(430), min(Design.y(596), height - dockHeight)))
                dock(state, next: next, now: now)
                    .padding(.horizontal, Metric.margin)
                    .padding(.bottom, 14)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { dockHeight = $0 }
            }
            .frame(minHeight: height)
        }
        .underVeil()
        .opacity(leaving ? 0 : 1)
        .animation(.easeOut(duration: 0.4), value: leaving)
    }

    /// The way to every alarm and to Settings, without hunting through another page first.
    private var shortcuts: some View {
        HStack(spacing: 10) {
            if model.linked {
                Button { actions.tab(.device) } label: {
                    Label("All alarms", systemImage: "alarm")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .frame(height: 46)
                        .stageGlass(Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.93))
            }
            GlassButton(symbol: "gearshape", label: "Settings") { actions.profile() }
        }
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    // MARK: The time

    /// NOCTIS answers and takes alarms from the phone.
    private var reachable: Bool { model.alarms != nil && model.reach == .online && model.remote?.boardOffline != true }

    private var canSave: Bool { reachable && !starting && !applying }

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
        if (state.canEditAlarm && reachable) || canQueueOffline { return Shown(minutes: suggested, faint: 1, active: active) }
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
        if state.kind == .activeTracking {
            guard let started = sleep.started ?? model.remote?.night else { return "Sleeping" }
            return "Sleeping since " + started.formatted(date: .omitted, time: .shortened)
        }
        if choice != nil { return "Not set yet" }
        if next != nil { return (state.canEditAlarm || model.alarmsWaiting || canQueueOffline) ? "Wake up at" : "Last known alarm" }
        if grab.minutes != nil || pending != nil { return "Wake up at" }
        return ((state.canEditAlarm && reachable) || canQueueOffline) ? "No alarm set" : "Time now"
    }

    private func caption(_ minutes: Int, next: (alarm: DeviceAlarm, at: Date)?, state: TonightPresentation, now: Date) -> String {
        let moving = grab.minutes != nil || pending != nil
        if state.kind == .activeTracking, !moving {
            guard let next else { return "No alarm set" }
            return "Your alarm rings " + StageWords.until(next.at.timeIntervalSince(now))
        }
        guard next != nil || moving else {
            if state.canEditAlarm && reachable { return "A suggestion. Pull it to change it." }
            if canQueueOffline { return "Pull the time to queue one" }
            if !model.linked { return "NOCTIS isn’t linked yet" }
            if model.reach == .checking { return "Checking NOCTIS…" }
            return model.outOfReach ? "NOCTIS isn’t reachable" : "No alarm known"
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
        let day = StageWords.day(of: at, from: now)
        guard left >= 24 * 3600 else { return day + " · rings " + StageWords.until(left) }
        // "In 58 h" means nothing to anyone: the morning it rings does.
        let word = day == "Today" || day == "Tomorrow" ? day.lowercased() : day
        return "Rings " + word + (Calendar.current.component(.hour, from: at) < 12 ? " morning" : "")
    }

    /// A time was let go of. For an alarm that repeats, ask which mornings it is for. Otherwise send it, unless the finger comes
    /// back within a moment.
    private func choose(_ minutes: Int, next: DeviceAlarm?, now: Date) {
        // A time chosen just before this one, and not confirmed yet, belongs to the same alarm.
        let latest = [unsent, travelling].compactMap { $0 }.first { next == nil || $0.id == next?.id }
        problem = nil
        changed = nil
        waiting?.cancel()
        if let current = latest ?? next, !current.days.isEmpty {
            guard minutes != current.hour * 60 + current.minute else {
                keepUsual()
                return
            }
            choice = Choice(alarm: current, minutes: minutes)
            pending = minutes
            World.shared.show(time: Double(minutes))
            World.shared.visit(minutes)
            return
        }
        choice = nil
        var alarm = latest ?? next ?? DeviceAlarm(days: [], window: preview.isOn ? 30 : window, zone: model.remote?.boardZone, tone: tone)
        alarm.hour = minutes / 60
        alarm.minute = minutes % 60
        alarm = alarm.movedOn(after: now)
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
        let time = AlarmFace.clock(minutes: minutes)
        let note = (latest ?? next).map { Changed(title: "Changed to \(time)", detail: "Rings once", undo: .changed($0)) }
            ?? Changed(title: "Set for \(time)", detail: "Rings once", undo: .added(alarm.id))
        send(note, after: .milliseconds(550))
    }

    private func send(_ note: Changed, after wait: Duration) {
        waiting = Task {
            try? await Task.sleep(for: wait)
            guard !Task.isCancelled else { return }
            if await sendNewest() {
                changed = note
                try? await Task.sleep(for: .seconds(1.9))
            }
            settle()
        }
    }

    /// The page goes back to what NOCTIS has, unless something newer is on its way.
    private func settle() {
        guard !Task.isCancelled, grab.minutes == nil, unsent == nil, sending == nil, choice == nil else { return }
        pending = nil
        World.shared.comeBack()
    }

    private func keepUsual() {
        choice = nil
        pending = nil
        World.shared.comeBack()
    }

    private func moveEvery(_ choice: Choice, now: Date) {
        var alarm = choice.alarm
        alarm.hour = choice.minutes / 60
        alarm.minute = choice.minutes % 60
        self.choice = nil
        unsent = alarm
        pending = choice.minutes
        send(Changed(title: "Changed to \(AlarmFace.clock(minutes: choice.minutes))", detail: "Every \(choice.alarm.everyText)",
                     undo: .changed(choice.alarm)), after: .zero)
    }

    private func moveOnce(_ choice: Choice) {
        guard !applying else { return }
        applying = true
        problem = nil
        Task {
            defer { applying = false }
            await model.alarmSaveEnds()
            let now = adjustNow(Date())
            var list = model.alarms ?? []
            guard let i = list.firstIndex(where: { $0.id == choice.alarm.id }),
                  let once = list[i].justOnce(hour: choice.minutes / 60, minute: choice.minutes % 60, among: list, after: now) else {
                fail("NOCTIS can’t change just that morning now. Nothing was changed.")
                keepUsual()
                return
            }
            let usual = list[i]
            let day = StageWords.day(of: once.at, from: now)
            list[i] = once.skipped
            if !once.oneSave {
                guard await save(list) else {
                    // A skip still waiting on this phone, with no new time beside it, would be no alarm at all.
                    if model.alarmsWaiting { await restore(usual, without: once.extra.id) }
                    keepUsual()
                    return
                }
                list = model.alarms ?? list
            }
            list.append(once.extra)
            if await save(list) {
                changed = Changed(title: "Changed to \(AlarmFace.clock(minutes: choice.minutes))", detail: "Just \(day.lowercasedDay)",
                                  undo: .justOnce(extra: once.extra.id, usual: usual))
                self.choice = nil
                AlarmCelebration.shared.show(once.extra)
                try? await Task.sleep(for: .seconds(1.9))
                settle()
                return
            }
            if !once.oneSave {
                // The skip got there and the new time didn't: take the skip back.
                if await restore(usual, without: once.extra.id) {
                    fail("NOCTIS didn’t take the new time. Your \(AlarmSheet.time(usual)) alarm is as before.")
                } else {
                    fail("Check your alarm. NOCTIS may skip \(AlarmSheet.time(usual)) \(day.lowercasedDay) without the new time. Open it and turn Skip once off.")
                }
            }
            keepUsual()
        }
    }

    @discardableResult
    private func restore(_ usual: DeviceAlarm, without extra: String) async -> Bool {
        var list = model.alarms ?? []
        list.removeAll { $0.id == extra }
        if let i = list.firstIndex(where: { $0.id == usual.id }) { list[i] = usual }
        return await save(list)
    }

    private func undo(_ what: Changed) {
        guard !applying else { return }
        applying = true
        problem = nil
        Task {
            defer { applying = false }
            await model.alarmSaveEnds()
            var list = model.alarms ?? []
            switch what.undo {
            case .added(let id):
                list.removeAll { $0.id == id }
            case .changed(let old):
                if let i = list.firstIndex(where: { $0.id == old.id }) { list[i] = old.movedOn(after: adjustNow(Date())) }
            case .justOnce(let extra, let usual):
                list.removeAll { $0.id == extra }
                if let i = list.firstIndex(where: { $0.id == usual.id }) { list[i] = usual }
            }
            if await save(list) {
                changed = nil
                Haptics.success()
            }
        }
    }

    /// Sends a whole list. False when NOCTIS didn't take it; the reason is then on the page.
    private func save(_ list: [DeviceAlarm]) async -> Bool {
        await model.alarmSaveEnds()
        switch await model.saveAlarmsWithOutcome(list.sorted { ($0.hour, $0.minute) < ($1.hour, $1.minute) }) {
        case .saved:
            return true
        case .conflict(_, _, let message), .failed(let message, _):
            fail(message)
            return false
        }
    }

    private func fail(_ message: String, alarm: DeviceAlarm? = nil) {
        problem = message
        failed = alarm
        failedAt = model.alarmsConfirmedAt
        Haptics.warning()
    }

    private func turnOn(_ alarm: DeviceAlarm) {
        guard !applying else { return }
        applying = true
        problem = nil
        Task {
            defer { applying = false }
            switch await AlarmCoordinator.commit(.save(alarm), on: model) {
            case .saved:
                break
            case .conflict(_, _, let message), .failed(let message, _):
                fail(message, alarm: alarm)
            }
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
                fail(message, alarm: wanted)
                return false
            }
        }
        sending = work
        return await work.value
    }

    // MARK: Under NOCTIS

    @ViewBuilder private func dock(_ state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        VStack(spacing: 12) {
            errorCard
            if model.alarmsWaiting {
                WaitingAlarmNote()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .stageGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
            }
            if let choice {
                choicePanel(choice, now: now)
            } else {
                if let changed, canSave {
                    NightCard(title: changed.title, detail: changed.detail) {
                        SmallPill(title: "Undo") { undo(changed) }
                    }
                    .transition(.opacity)
                } else {
                    card(state, next: next, now: now)
                }
                mainButton(state, now: now)
            }
            VStack(spacing: 4) {
                if starting && !leaving {
                    Text("Starting on NOCTIS…").font(.footnote.weight(.medium)).foregroundStyle(.white)
                }
                // The card above already says it while "Ready for tonight" or the offline card is up.
                if showsStatus(state, next: next, now: now) {
                    Label(status(state, next: next?.alarm, now: now), systemImage: statusIcon(state))
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.white)
                        .contentTransition(.symbolEffect(.replace))
                        .multilineTextAlignment(.center)
                }
                if model.linked && !preview.isOn && state.kind == .evening { StartSleepSiriTip() }
                SampleBanner(inline: true)
            }
        }
        .animation(Pace.settle, value: state.kind)
        .animation(Pace.settle, value: problem)
        .animation(Pace.settle, value: choice)
        .animation(Pace.settle, value: changed)
        .animation(Pace.settle, value: model.alarms)
        .animation(Pace.settle, value: model.alarmsWaiting)
    }

    @ViewBuilder private var errorCard: some View {
        let sync = sleep.syncError == dismissed ? nil : sleep.syncError
        if let error = problem ?? sync {
            VStack(alignment: .leading, spacing: 4) {
                Notice(text: error, kind: .error)
                HStack(spacing: 10) {
                    if problem == nil {
                        SmallPill(title: "Try again", prominent: true) { beginSleep() }
                    } else if let failed, canSave {
                        SmallPill(title: "Try again", prominent: true) { turnOn(failed) }
                    }
                    SmallPill(title: "Dismiss") {
                        problem = nil
                        failed = nil
                        dismissed = sleep.syncError
                    }
                }
            }
            .padding(14)
            .stageGlass(RoundedRectangle(cornerRadius: 20, style: .continuous))
            .transition(.opacity)
        }
    }

    /// Which mornings the new time is for. The usual alarm stays as it is until one is chosen.
    private func choicePanel(_ choice: Choice, now: Date) -> some View {
        let time = AlarmFace.clock(minutes: choice.minutes)
        let once = choice.alarm.justOnce(hour: choice.minutes / 60, minute: choice.minutes % 60,
                                         among: model.alarms ?? [], after: now)
        let every = "Every \(choice.alarm.everyText)"
        return VStack(spacing: 8) {
            NightCard(title: "Change to \(time)?",
                      detail: once != nil ? "Your alarm is \(AlarmSheet.time(choice.alarm)), every \(choice.alarm.everyText)."
                      : "Your alarm is \(AlarmSheet.time(choice.alarm)). NOCTIS can’t change just one morning of it right now.") {
                EmptyView()
            }
            if let once {
                StageButton(title: "Just \(StageWords.day(of: once.at, from: now).lowercasedDay)", busy: applying) { moveOnce(choice) }
                    .disabled(!reachable)
                PillButton(title: every, kind: .secondary) { moveEvery(choice, now: now) }
                    .disabled(!canSave)
            } else {
                StageButton(title: every, busy: applying) { moveEvery(choice, now: now) }
                    .disabled(!canSave)
            }
            PillButton(title: "Keep \(AlarmSheet.time(choice.alarm))", kind: .quiet) { keepUsual() }
                .disabled(applying)
        }
    }

    /// One thing worth knowing now, never two: what is wrong, whether tonight is ready, what was skipped, how last night went, or
    /// a better time to wake.
    @ViewBuilder private func card(_ state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> some View {
        let hour = Calendar.current.component(.hour, from: now)
        if state.kind == .disconnected {
            if model.linked { offlineCard(now: now) }
        } else if state.kind == .activeTracking {
            EmptyView()
        } else if let next, let ready = readiness(next, now: now) {
            readyCard(ready, next: next, now: now)
        } else if let skip = skipped(now: now) {
            NightCard(title: skip.title, detail: skip.detail) { undoSkip }
        } else if (4..<13).contains(hour), let last = desk.insights.last, now.timeIntervalSince(last.night.end) < 14 * 3600 {
            Button { actions.tab(.sleep) } label: {
                NightCard(title: last.estimate.isReadable ? "You slept about \(sleepDuration(last.estimate.asleep * 60))" : "Last night is ready",
                          detail: desk.insights.reading(of: last).headline) { Chevron() }
            }
            .buttonStyle(PressStyle(scale: 0.98))
            .accessibilityHint("Opens the Sleep page")
        } else if hour >= 17 || hour < 4, let next, next.at.timeIntervalSince(now) < 18 * 3600 {
            idea(next, now: now)
        }
    }

    private func skipped(now: Date) -> (title: String, detail: String)? {
        guard canSave, let alarm = model.alarms?.first(where: { $0.omit != nil && $0.on }), let omit = alarm.omit else { return nil }
        return ("\(AlarmSheet.time(alarm)) skipped", DeviceAlarm.friendlyDateKey(omit, now: now, calendar: alarm.resolvedCalendar()))
    }

    private var undoSkip: some View {
        SmallPill(title: "Undo") {
            Task { if await model.undoSkipAlarm() { Haptics.success() } else { Haptics.warning() } }
        }
        .disabled(model.changingControl || model.isSavingAlarms)
        .accessibilityLabel("Undo skip")
    }

    /// What happened and what still works, in one place. The button under it tries again.
    private func offlineCard(now: Date) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("NOCTIS isn’t reachable").font(.subheadline.weight(.semibold))
            if let note = model.outNote { Text(note).font(.footnote) }
            if model.reach == .offline { Text("Alarms saved on NOCTIS still ring.").font(.footnote) }
            if let heard = lastHeard(now: now) { Text(heard).font(.footnote) }
            DisclosureGroup("How to start without Wi-Fi") {
                Text("Swipe down on NOCTIS and tap Start sleep.")
                    .font(.footnote)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.footnote.weight(.semibold))
            .tint(.white)
        }
        .foregroundStyle(.white)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .stageGlass(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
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
            if let skip = skipped(now: now) {
                HStack(spacing: 8) {
                    Label("\(skip.title), \(skip.detail.lowercasedDay)", systemImage: "forward.end.fill")
                        .foregroundStyle(.white)
                    Spacer(minLength: 8)
                    undoSkip
                }
                .font(.footnote.weight(.medium))
            }
            if let easier, canSave, grab.minutes == nil, pending == nil {
                HStack(spacing: 8) {
                    Label("\(AlarmFace.clock(minutes: easier)) may be an easier wake-up", systemImage: "moon.zzz.fill")
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    Spacer(minLength: 8)
                    SmallPill(title: "Set", prominent: true) {
                        Haptics.selection()
                        choose(easier, next: next.alarm, now: now)
                    }
                    .accessibilityLabel("Wake me at \(AlarmFace.clock(minutes: easier))")
                }
                .font(.footnote.weight(.medium))
            } else if let event = event(now) {
                Label("First up: " + event, systemImage: "calendar")
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(.white)
                    .lineLimit(2)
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
            NightCard(title: "Easier wake-up",
                      detail: "\(AlarmFace.clock(minutes: easier)) may fall between two sleep cycles."
                          + (event(now).map { "\nFirst up: " + $0 } ?? "")) {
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

    @ViewBuilder private func mainButton(_ state: TonightPresentation, now: Date) -> some View {
        switch state.primaryAction {
        case .startSleep, .reviewLastNight:
            startButton
        case .returnToSleepMode:
            StageButton(title: state.primaryAction.title) {
                if sleep.isTracking { sleep.showNight() } else { sleep.receiveBoardNight(model.remote, asked: true) }
            }
        case .setAlarm:
            alarmButtons(now: now)
        case .refreshDevice where model.reach == .checking:
            StageButton(title: "Checking NOCTIS…") {}
                .disabled(true)
        case .refreshDevice:
            StageButton(title: state.primaryAction.title, busy: model.isRefreshing) { model.refresh(force: true) }
        case .linkDevice:
            StageButton(title: state.primaryAction.title) { actions.tab(.device) }
        }
    }

    private var startButton: some View {
        StageButton(title: "Start sleep", busy: starting && !leaving) { beginSleep() }
    }

    /// With no alarm on: a night can still start, and an alarm that was switched off comes back before a new one is made.
    @ViewBuilder private func alarmButtons(now: Date) -> some View {
        let off = offAlarm(now: now)
        let full = (model.alarms?.count ?? 0) >= DeviceAlarm.limit
        if off == nil && full {
            if sleep.canStart { startButton }
            PillButton(title: "Manage alarms", kind: .secondary) { actions.tab(.device) }
        } else {
            let title = off.map { "Turn on \(AlarmSheet.time($0))" } ?? "Set \(AlarmFace.clock(minutes: suggested))"
            let act: () -> Void = {
                if let off { turnOn(off) } else { actions.newAlarm(suggested / 60, suggested % 60) }
            }
            if sleep.canStart {
                startButton
                PillButton(title: title, kind: .secondary, busy: applying, action: act)
            } else {
                StageButton(title: title, busy: applying, action: act)
                if off != nil && !full {
                    PillButton(title: "Set a new alarm", kind: .quiet) { actions.newAlarm(suggested / 60, suggested % 60) }
                }
            }
        }
    }

    /// The switched-off alarm that would ring soonest, as it would be once switched on.
    private func offAlarm(now: Date) -> DeviceAlarm? {
        let ready = (model.alarms ?? []).filter { !$0.on }.map { alarm -> DeviceAlarm in
            var on = alarm
            on.on = true
            on.omit = nil
            return on.movedOn(after: now)
        }
        return DeviceAlarm.nextRing(ready, after: now)?.alarm
    }

    private func lastHeard(now: Date) -> String? {
        model.alarmsConfirmedAt.map { "Last heard from NOCTIS " + Words.ago($0, now: now) }
    }

    private func showsStatus(_ state: TonightPresentation, next: (alarm: DeviceAlarm, at: Date)?, now: Date) -> Bool {
        guard model.linked, !preview.isOn, state.kind != .activeTracking else { return false }
        if model.isSavingAlarms { return true }
        return state.kind != .disconnected && readiness(next, now: now) == nil
    }

    private func status(_ state: TonightPresentation, next: DeviceAlarm?, now: Date) -> String {
        if model.isSavingAlarms { return "Waiting for NOCTIS" }
        if model.alarmsWaiting { return "Change not on NOCTIS yet" }
        if model.reach == .checking { return "Checking NOCTIS…" }
        if state.kind == .stale { return lastHeard(now: now) ?? "Waiting for NOCTIS" }
        if model.alarmsConfirmedAt == nil { return "Waiting for NOCTIS" }
        guard let next else { return "NOCTIS is ready" }
        if next.days.isEmpty { return "Set on NOCTIS, once" }
        // "weekdays" reads well in a sentence; "Mon, Wed" keeps its capitals.
        let presets: [[Int]] = [[1, 2, 3, 4, 5, 6, 7], [1, 2, 3, 4, 5], [6, 7]]
        return "Set on NOCTIS, " + (presets.contains(next.days) ? next.daysText.lowercased() : next.daysText)
    }

    private func statusIcon(_ state: TonightPresentation) -> String {
        if state.kind == .stale || model.isSavingAlarms || model.alarmsWaiting || model.alarmsConfirmedAt == nil
            || model.reach == .checking { return "clock" }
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
        dismissed = nil
        problem = nil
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
            // The words only leave when the night is sure to begin at once (sample data). A real NOCTIS can take seconds to
            // answer, so the page stays and says it is starting.
            if !reduceMotion && !World.shared.still {
                World.shared.face.act(.yawn)
                Haptics.liftOff()
                if preview.isOn {
                    leaving = true
                    World.shared.house.target = 0
                    try? await Task.sleep(for: .milliseconds(620))
                }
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

private extension String {
    /// "today" and "tomorrow" inside a sentence; a day's name keeps its capital.
    var lowercasedDay: String { self == "Today" || self == "Tomorrow" ? lowercased() : self }
}
