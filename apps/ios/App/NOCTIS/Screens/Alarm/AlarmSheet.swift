import SwiftUI
import NoctisCore

/// Setting an alarm, over the same lake: the time large in the sky of that hour, the easiest times to wake, the days, how early
/// NOCTIS may ring, and the sound. The button at the bottom saves it, and switches it on.
struct AlarmSheet: View {
    enum Result { case save(DeviceAlarm), delete(String) }

    enum ScheduleMode: Int {
        case repeating = 0
        case oneOff = 1
    }

    let isNew: Bool
    let capabilities: AlarmCapabilities
    let commit: (Result) async -> AlarmSaveOutcome
    var latestAlarmVersion: (String) -> DeviceAlarm? = { _ in nil }
    /// Every alarm on NOCTIS, to know which one rings next.
    var allAlarms: () -> [DeviceAlarm] = { [] }
    var initialConflictMessage: String? = nil
    let close: () -> Void

    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.dynamicTypeSize) private var typeSize

    @State private var original: DeviceAlarm
    @State private var alarm: DeviceAlarm
    @State private var scheduleMode: ScheduleMode
    @State private var oneOffDate: Date
    @State private var busy = false
    @State private var deleting = false
    @State private var confirmDiscard = false
    /// What was asked for last, so "Keep mine" after a Delete deletes instead of saving.
    @State private var lastResult: Result?
    @State private var saveError: String?
    @State private var conflictState: ConflictBanner?
    @State private var canKeepClockTone: Bool
    @State private var confirmDelete = false
    @State private var grab = TimeGrab()
    @State private var showsWheel = false
    @State private var showsSounds = false
    @State private var arrived = false
    @State private var desk = SleepDesk.shared

    struct ConflictBanner: Equatable {
        let message: String
        let revision: Int?
        let serverSummary: String
    }

    init(
        alarm: DeviceAlarm,
        isNew: Bool,
        capabilities: AlarmCapabilities = AlarmCapabilities(),
        initialConflictMessage: String? = nil,
        commit: @escaping (Result) async -> AlarmSaveOutcome,
        latestAlarmVersion: @escaping (String) -> DeviceAlarm? = { _ in nil },
        allAlarms: @escaping () -> [DeviceAlarm] = { [] },
        close: @escaping () -> Void
    ) {
        self.close = close
        self.isNew = isNew
        self.capabilities = capabilities
        self.initialConflictMessage = initialConflictMessage
        self.commit = commit
        self.latestAlarmVersion = latestAlarmVersion
        self.allAlarms = allAlarms
        // A new alarm rings once, the next morning, the same as one pulled on Tonight. Repeating is chosen here.
        var start = alarm
        if isNew { start.days = [] }
        _original = State(initialValue: start)
        _alarm = State(initialValue: start)
        _canKeepClockTone = State(initialValue: !isNew && alarm.tone == nil)
        let cal = alarm.resolvedCalendar(.current)
        let now = Date()
        let isOneOff = alarm.days.isEmpty && alarm.date != nil
        _scheduleMode = State(initialValue: isOneOff ? .oneOff : .repeating)
        _oneOffDate = State(initialValue: alarm.oneOffDate(calendar: cal) ?? (cal.date(byAdding: .day, value: 1, to: now) ?? now))
        _conflictState = State(initialValue: initialConflictMessage.map {
            ConflictBanner(message: $0, revision: nil, serverSummary: "Latest alarm list loaded from NOCTIS.")
        })
    }

    static func time(_ a: DeviceAlarm) -> String { AlarmFace.clock(minutes: a.hour * 60 + a.minute) }

    // MARK: The page

    private var minutes: Int { alarm.hour * 60 + alarm.minute }

    var body: some View {
        ScrollViewReader { scroll in
            page
                .onChange(of: conflictState) { _, conflict in
                    if conflict != nil { withAnimation(Pace.page) { scroll.scrollTo("conflict", anchor: .center) } }
                }
        }
    }

    private var page: some View {
        ScrollView {
            ZStack(alignment: .top) {
                NoctisTouch()
                    .frame(height: Design.y(470) - Design.y(235))
                    .padding(.top, Design.y(235))
                // "in 8 h 20 min" keeps counting while the page is open.
                TimelineView(.everyMinute) { _ in ClockWords(label: "Wake up at", caption: caption) }
                    .allowsHitTesting(false)
                TimeHandle(grab: grab, minutes: minutes, tapHint: "Swipe up or down to change it. Double tap for the exact time.",
                           choose: { set($0) }, tap: { showsWheel = true })
                    .padding(.top, Design.y(165) - TimeHandle.height / 2 * Design.scale)
                    .disabled(busy)
                choices.padding(.top, Design.y(478)).rises(arrived)
            }
            .frame(maxWidth: .infinity)
            .movesWorld(true)
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .overlay(alignment: .top) { bar }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer }
        .contentShape(Rectangle())
        .sheet(isPresented: $showsWheel) { ExactTimeSheet(hour: $alarm.hour, minute: $alarm.minute) }
        .sheet(isPresented: $showsSounds) { SoundSheet(alarm: $alarm, canKeepClockTone: canKeepClockTone) }
        .onChange(of: showsWheel || showsSounds) { _, shown in if shown { Haptics.bloom() } }
        .onChange(of: minutes) { _, now in
            syncOneOffDateKeyIfNeeded()
            World.shared.show(time: Double(now))
            World.shared.visit(now)
        }
        .onAppear {
            World.shared.faint.target = 1
            World.shared.show(time: Double(minutes))
            World.shared.visit(minutes)
            grab.easy = Set(easy.map(\.minutes))
            arrived = true
        }
        .onDisappear { grab.cancel() }
        .confirmationDialog("Delete this alarm?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await run(.delete(alarm.id)) } }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Discard changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { close() }
            Button("Keep editing", role: .cancel) {}
        }
        .accessibilityAction(.escape) { if !busy { leave() } }
    }

    private func set(_ minutes: Int) {
        alarm.hour = minutes / 60
        alarm.minute = minutes % 60
    }

    /// The alarm as it will be sent. A date that is over moves to the next one, and a skip that NOCTIS couldn't keep is left out.
    private var wanted: DeviceAlarm {
        let now = adjustNow(Date())
        // Setting an alarm here means it should ring: one that was switched off comes back on.
        var result = alarm
        result.on = true
        result = result.movedOn(after: now)
        let untouched = alarm.omit == original.omit && alarm.hour == original.hour && alarm.minute == original.minute
            && alarm.days == original.days
        if result.omit != nil, !untouched, !(result.isSkipped(after: now) && result.canSkip(among: allAlarms(), after: now)) {
            result.omit = nil
        }
        return result
    }

    private var caption: String {
        if !original.on { return "Switched off now. Saving turns it on" }
        let shown = grab.minutes ?? minutes, now = adjustNow(Date())
        var moving = alarm
        moving.hour = shown / 60
        moving.minute = shown % 60
        if moving.on { moving = moving.movedOn(after: now) }
        let left = AlarmFace.caption(moving, now: now)
        return left.hasPrefix("in ") ? "Rings " + left : left
    }

    private func leave() {
        if alarm != original { confirmDiscard = true } else { close() }
    }

    private var bar: some View {
        ZStack {
            Text(isNew ? "New alarm" : "Edit alarm")
                .font(.headline)
                .foregroundStyle(.white)
                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                .accessibilityAddTraits(.isHeader)
            HStack {
                GlassButton(symbol: "xmark", label: "Close") { leave() }.disabled(busy)
                Spacer()
            }
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 4)
        .padding(.bottom, 10)
        // So scrolled words pass under the bar, not through it.
        .background {
            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .top)
                .allowsHitTesting(false)
        }
    }

    /// Save, and whatever went wrong, always in sight.
    private var footer: some View {
        VStack(spacing: 8) {
            // Kept to send later: say so, with the way to call it back.
            if saveError != nil {
                WaitingAlarmNote()
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            if let saveError {
                Notice(text: saveError, kind: .error)
                    .padding(12)
                    .background(Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
            }
            StageButton(title: saveTitle, busy: busy && !deleting) {
                Task { await run(.save(wanted)) }
            }
            .disabled(deleting)
        }
        .padding(.horizontal, Metric.margin)
        .padding(.vertical, 8)
        .background {
            LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea(edges: .bottom)
                .allowsHitTesting(false)
        }
        .animation(Pace.page, value: saveError)
    }

    private var easy: [(minutes: Int, sleep: Double)] { desk.insights.easyWakes() }

    private var choices: some View {
        VStack(alignment: .leading, spacing: 22) {
            if let conflictState { conflictBanner(conflictState).id("conflict").transition(.opacity) }
            if !easy.isEmpty { easiest }
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    schedule
                    line
                    window
                    line
                    sound
                }
            }
            if capabilities.supportsVolume { AlarmVolume(volume: $alarm.volume) }
            ending
            SampleBanner(inline: true)
        }
        .animation(Pace.page, value: conflictState)
        .animation(Pace.page, value: scheduleMode)
        .padding(.horizontal, Metric.margin)
        .padding(.bottom, 40)
    }

    private var line: some View { Hairline().padding(.leading, Metric.rowPadding) }

    // MARK: The easiest times

    private var easiest: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Estimated times between sleep cycles").noctis(.small, .nightSecondary)
                .fixedSize(horizontal: false, vertical: true)
            chipLayout {
                ForEach(easy, id: \.minutes) { item in
                    let on = item.minutes == (grab.minutes ?? minutes)
                    Button {
                        Haptics.land()
                        set(item.minutes)
                    } label: {
                        VStack(spacing: 2) {
                            Text(AlarmFace.clock(minutes: item.minutes)).font(.headline).monospacedDigit()
                            Text("\(sleepDuration(item.sleep * 60)) sleep").font(.caption)
                                .foregroundStyle(on ? Color.black.opacity(0.7) : .white.opacity(0.85))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                        .foregroundStyle(on ? .black : .white)
                        .frame(maxWidth: .infinity, minHeight: 58)
                        .padding(.horizontal, 4)
                        .background(on ? Color.white : Ink.card, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(PressStyle(scale: 0.93, haptic: false))
                    .animation(Pace.touch, value: on)
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(on ? .isSelected : [])
                }
            }
        }
    }

    private var chipLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
    }

    // MARK: Days

    private var schedule: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Repeat").noctis(.label)
                Spacer()
                Text(AlarmFace.days(wanted, now: adjustNow(Date()))).noctis(.small, .secondary).contentTransition(.opacity)
            }
            GlideChoice(items: Self.presetNames, selected: presetIndex, choose: choosePreset)
            if scheduleMode == .repeating {
                DayCircles(days: $alarm.days).transition(.opacity)
                if alarm.days.isEmpty {
                    Text("With no days picked it rings once, the next time it is \(Self.time(alarm)).")
                        .noctis(.footnote, .secondary).fixedSize(horizontal: false, vertical: true).transition(.opacity)
                }
            } else {
                datePicker.transition(.opacity)
            }
        }
        .padding(Metric.rowPadding)
        .animation(Pace.page, value: alarm.days)
    }

    /// The days of the first three presets; the fourth is one date.
    private static let presets: [[Int]] = [[1, 2, 3, 4, 5, 6, 7], [1, 2, 3, 4, 5], [6, 7]]

    private static let presetNames = ["Every day", "Weekdays", "Weekends", "One date"]

    private var presetIndex: Int? {
        scheduleMode == .oneOff ? Self.presets.count : Self.presets.firstIndex(of: alarm.days)
    }

    private func choosePreset(_ i: Int) {
        if Self.presets.indices.contains(i) {
            scheduleMode = .repeating
            alarm.date = nil
            alarm.days = Self.presets[i]
        } else {
            scheduleMode = .oneOff
            alarm.setOneOffDate(oneOffDate)
        }
    }

    /// The phone's own calendar, in the zone of the clock: the day picked here is the day it rings there.
    private var clockCalendar: Calendar {
        var calendar = Calendar.current
        calendar.timeZone = alarm.resolvedCalendar().timeZone
        return calendar
    }

    private var datePicker: some View {
        DatePicker(
            "Date",
            selection: Binding(
                get: { wanted.oneOffDate() ?? oneOffDate },
                set: { picked in
                    Haptics.selection()
                    oneOffDate = picked
                    alarm.setOneOffDate(picked)
                }
            ),
            in: clockCalendar.startOfDay(for: adjustNow(Date()))...,
            displayedComponents: .date
        )
        .datePickerStyle(.compact)
        .environment(\.calendar, clockCalendar)
        .environment(\.timeZone, clockCalendar.timeZone)
        .frame(minHeight: 44)
    }

    // MARK: Early, and the sound

    private var window: some View {
        VStack(alignment: .leading, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Wake me early").noctis(.label)
                Text(windowLine).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true).contentTransition(.numericText())
            }
            WakeWindowTrack(window: $alarm.window)
        }
        .padding(Metric.rowPadding)
        .animation(Pace.state, value: alarm.window)
    }

    private var windowLine: String {
        guard alarm.window > 0 else { return "Rings at \(AlarmFace.clock(minutes: minutes)) exactly" }
        return "Between \(AlarmFace.clock(minutes: minutes - alarm.window)) and \(AlarmFace.clock(minutes: minutes)), "
            + "if the room sounds like you’re stirring"
    }

    private var sound: some View {
        Button { showsSounds = true } label: {
            HStack {
                Text("Sound").noctis(.label)
                Spacer()
                Text(alarm.toneDisplayName ?? "Current sound").noctis(.small, .secondary).contentTransition(.opacity)
                Chevron()
            }
            .padding(.horizontal, Metric.rowPadding)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(RowPressStyle())
    }

    @ViewBuilder private var ending: some View {
        let now = adjustNow(Date())
        let nextKey = alarm.nextOccurrenceDateKey(after: now)
        VStack(spacing: 22) {
            if let nextKey, alarm.isSkipped(after: now) || alarm.canSkip(among: allAlarms(), after: now) { skipRow(nextKey, now: now) }
            if !isNew {
                PillButton(title: "Delete alarm", kind: .destructive, busy: deleting) { confirmDelete = true }
                    .disabled(busy)
            }
        }
    }

    /// Only for the alarm NOCTIS rings next: it can't skip any other.
    private func skipRow(_ nextKey: String, now: Date) -> some View {
        let day = DeviceAlarm.friendlyDateKey(nextKey, now: now, calendar: alarm.resolvedCalendar())
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skip once").noctis(.label)
                Text("Stays quiet \(day), then carries on as set.")
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Toggle("Skip once, \(day)", isOn: Binding(
                get: { alarm.omit == nextKey },
                set: { skip in alarm.omit = skip ? nextKey : nil }
            ))
            .tint(Ink.green)
            .labelsHidden()
        }
    }

    // MARK: The button

    private var saveTitle: String {
        if saveError != nil || conflictState != nil { return "Try again" }
        return original.on ? "Set on NOCTIS" : "Turn on and set"
    }

    // MARK: When NOCTIS has something else

    private func conflictBanner(_ conflict: ConflictBanner) -> some View {
        Tile(selected: true) {
            VStack(alignment: .leading, spacing: 10) {
                Text("NOCTIS has a different alarm").noctis(.headline, .accent)
                Text(conflict.message + " Your changes are still here.")
                    .noctis(.small, .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(conflict.serverSummary)
                    .noctis(.footnote, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) { conflictChoices }
                    VStack(alignment: .leading, spacing: 6) { conflictChoices }
                }
            }
        }
    }

    @ViewBuilder private var conflictChoices: some View {
        if case .delete? = lastResult {
            SmallPill(title: "Delete anyway", prominent: true, busy: busy) {
                Task { await run(.delete(alarm.id)) }
            }
        } else {
            SmallPill(title: "Keep mine", prominent: true, busy: busy) {
                Task { await run(.save(wanted)) }
            }
        }
        if let latest = latestAlarmVersion(alarm.id) {
            SmallPill(title: "Use NOCTIS’s") { use(latest) }
        }
    }

    private func use(_ latest: DeviceAlarm) {
        original = latest
        alarm = latest
        canKeepClockTone = latest.tone == nil
        scheduleMode = (latest.days.isEmpty && latest.date != nil) ? .oneOff : .repeating
        if let d = latest.oneOffDate(calendar: latest.resolvedCalendar(.current)) { oneOffDate = d }
        conflictState = nil
    }

    private func syncOneOffDateKeyIfNeeded() {
        if scheduleMode == .oneOff {
            alarm.setOneOffDate(oneOffDate)
        }
    }

    private func run(_ result: Result) async {
        guard !busy else { return }
        lastResult = result
        if !isNew, conflictState == nil, latestAlarmVersion(original.id) != original {
            conflictState = ConflictBanner(message: "This alarm changed while you were editing.", revision: nil,
                                           serverSummary: "Use the alarm on NOCTIS, or keep yours.")
            Haptics.warning()
            return
        }
        busy = true
        if case .delete = result { deleting = true }
        saveError = nil
        let outcome = await commit(result)
        busy = false
        deleting = false
        switch outcome {
        case .saved:
            conflictState = nil
            close()
        case .conflict(let latest, let revision, let message):
            let updatedMatch = latest.first(where: { $0.id == alarm.id })
            let summary = updatedMatch.map {
                "NOCTIS now has \(Self.time($0)), \(AlarmFace.days($0, now: adjustNow(Date())))."
            } ?? (isNew ? "This alarm isn’t set yet." : "This alarm is no longer on NOCTIS.")
            conflictState = ConflictBanner(message: message, revision: revision, serverSummary: summary)
        case .failed(let message, _):
            saveError = message
        }
    }
}

/// How loud the alarm is, felt in steps. An alarm NOCTIS gave no volume for says so until you move it.
private struct AlarmVolume: View {
    @Binding var volume: Int?

    private var level: Binding<Double> {
        Binding(
            get: { Double(volume ?? 70) },
            set: { raw in
                let next = Int(raw.rounded())
                guard next != volume else { return }
                Haptics.tick()
                volume = next
            }
        )
    }

    var body: some View {
        LabeledSection("Volume", trailing: volume.map { "\($0)%" } ?? "Current volume") {
            HStack(spacing: 12) {
                Image(systemName: "speaker.fill").foregroundStyle(Ink.secondary).accessibilityHidden(true)
                Slider(value: level, in: 10...100, step: 5) { Text("Alarm volume") }
                    .tint(Brand.dawn)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(Ink.secondary).accessibilityHidden(true)
            }
            .frame(minHeight: 44)
        }
    }
}

/// The sounds, each played as it is chosen.
private struct SoundSheet: View {
    @Binding var alarm: DeviceAlarm
    let canKeepClockTone: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SheetPage(title: "Sound", onClose: { dismiss() }) {
            AlarmTonePicker(tone: $alarm.tone, melodyTone: $alarm.melodyTone, explicitMelody: $alarm.explicitMelody,
                            canKeepClockTone: canKeepClockTone, volume: alarm.volume)
        }
    }
}

/// The system's own time wheel, for an exact time or for whoever prefers it.
private struct ExactTimeSheet: View {
    @Binding var hour: Int
    @Binding var minute: Int
    @Environment(\.dismiss) private var dismiss

    /// A plain winter day, so no change of the clocks ever hides an hour.
    private var time: Binding<Date> {
        let calendar = Calendar.current
        return Binding(
            get: { calendar.date(from: DateComponents(year: 2001, month: 1, day: 15, hour: hour, minute: minute)) ?? Date() },
            set: { picked in
                let parts = calendar.dateComponents([.hour, .minute], from: picked)
                hour = parts.hour ?? hour
                minute = parts.minute ?? minute
            }
        )
    }

    var body: some View {
        VStack(spacing: 8) {
            DatePicker("Wake time", selection: time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
            StageButton(title: "Done") { dismiss() }
        }
        .padding(.horizontal, Metric.margin)
        .padding(.top, 22)
        .padding(.bottom, 8)
        .presentationDetents([.height(340)])
        .presentationDragIndicator(.visible)
        .presentationBackground(Ink.card)
    }
}
