import SwiftUI
import NoctisCore

/// Setting an alarm: the sun on its dial, the days, how early NOCTIS may ring, the sound, and one button. The page takes on the
/// sky of the chosen time.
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
    var initialConflictMessage: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctisNow) private var adjustNow

    @State private var original: DeviceAlarm
    @State private var alarm: DeviceAlarm
    @State private var scheduleMode: ScheduleMode
    @State private var oneOffDate: Date
    @State private var busy = false
    @State private var saveError: String?
    @State private var staleWarning = false
    @State private var conflictState: ConflictBanner?
    @State private var canKeepClockTone: Bool
    @State private var confirmDelete = false
    /// A finger holds the dial: the page keeps still.
    @State private var turning = false
    @State private var showsWheel = false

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
        latestAlarmVersion: @escaping (String) -> DeviceAlarm? = { _ in nil }
    ) {
        self.isNew = isNew
        self.capabilities = capabilities
        self.initialConflictMessage = initialConflictMessage
        self.commit = commit
        self.latestAlarmVersion = latestAlarmVersion
        _original = State(initialValue: alarm)
        _alarm = State(initialValue: alarm)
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

    var body: some View {
        NavigationStack {
            ScrollView { page }
                .scrollDisabled(turning)
                .scrollBounceBehavior(.basedOnSize)
                .background { AlarmSkyWash(hour: alarm.hour, minute: alarm.minute) }
                .safeAreaInset(edge: .bottom, spacing: 0) { bar }
                .navigationTitle(isNew ? "New alarm" : "Edit alarm")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: {
                            Label("Close", systemImage: "xmark").labelStyle(.iconOnly)
                        }
                    }
                }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(turning || busy)
        .toasts()
        .sheet(isPresented: $showsWheel) { ExactTimeSheet(hour: $alarm.hour, minute: $alarm.minute) }
        .onChange(of: showsWheel) { _, shown in if shown { Haptics.bloom() } }
        .onChange(of: [alarm.hour, alarm.minute]) { _, _ in syncOneOffDateKeyIfNeeded() }
        .confirmationDialog("Delete this alarm?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await run(.delete(alarm.id)) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    private var page: some View {
        VStack(alignment: .leading, spacing: 34) {
            top
            schedule.arrives(1)
            window.arrives(2)
            sound.arrives(3)
            if capabilities.supportsVolume { AlarmVolume(volume: $alarm.volume).arrives(4) }
            ending.arrives(5)
        }
        .animation(Pace.page, value: conflictState)
        .animation(Pace.page, value: scheduleMode)
        .animation(Pace.page, value: alarm.days.isEmpty)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, Metric.margin)
        .padding(.top, 6)
        .padding(.bottom, 28)
    }

    private var top: some View {
        VStack(alignment: .leading, spacing: 18) {
            SampleBanner(inline: true)
            if let conflictState { conflictBanner(conflictState).transition(.opacity) }
            // "in 8 h 20 min" keeps counting while the page is open.
            TimelineView(.everyMinute) { _ in
                WakeDial(hour: $alarm.hour, minute: $alarm.minute, window: alarm.window,
                         caption: AlarmFace.caption(alarm, now: adjustNow(Date())),
                         onTurning: { turning = $0 }, onExact: { showsWheel = true })
            }
        }
    }

    // MARK: Days

    private var schedule: some View {
        LabeledSection("Days", trailing: AlarmFace.days(alarm, now: adjustNow(Date()))) {
            VStack(alignment: .leading, spacing: 14) {
                GlideChoice(items: Self.presetNames, selected: presetIndex, choose: choosePreset)
                if scheduleMode == .repeating {
                    DayCircles(days: $alarm.days).transition(.opacity)
                    if alarm.days.isEmpty {
                        Footnote("With no days picked it rings once, the next time it is \(Self.time(alarm)).")
                            .transition(.opacity)
                    }
                } else {
                    datePicker.transition(.opacity)
                }
            }
        }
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

    private var datePicker: some View {
        DatePicker(
            "Date",
            selection: Binding(
                get: { oneOffDate },
                set: { picked in
                    Haptics.selection()
                    oneOffDate = picked
                    alarm.setOneOffDate(picked)
                }
            ),
            in: Calendar.current.startOfDay(for: adjustNow(Date()))...,
            displayedComponents: .date
        )
        .datePickerStyle(.compact)
        .frame(minHeight: 44)
    }

    // MARK: Wake window

    private var window: some View {
        LabeledSection("Wake window", trailing: alarm.window == 0 ? "Off" : "\(alarm.window) min") {
            VStack(alignment: .leading, spacing: 10) {
                WakeWindowTrack(window: $alarm.window)
                Footnote(windowLine)
            }
        }
    }

    /// The earliest and the latest it can ring, in one line.
    private var windowLine: String {
        let ring = alarm.hour * 60 + alarm.minute
        guard alarm.window > 0 else { return "NOCTIS rings at \(AlarmFace.clock(minutes: ring)) exactly." }
        let first = ring - alarm.window
        let early = AlarmFace.clock(minutes: first) + (first < 0 ? " the evening before" : "")
        return "During a tracked night, room sound may ring it from \(early). The latest is \(AlarmFace.clock(minutes: ring))."
    }

    // MARK: Sound, skipping, deleting

    private var sound: some View {
        LabeledSection("Sound", trailing: alarm.toneDisplayName) {
            AlarmTonePicker(
                tone: $alarm.tone,
                melodyTone: $alarm.melodyTone,
                explicitMelody: $alarm.explicitMelody,
                canKeepClockTone: canKeepClockTone
            )
        }
    }

    @ViewBuilder private var ending: some View {
        let now = adjustNow(Date())
        let nextKey = alarm.nextOccurrenceDateKey(after: now)
        VStack(spacing: 22) {
            if !isNew || nextKey != nil { skipRow(nextKey, now: now) }
            if !isNew {
                PillButton(title: "Delete alarm", kind: .destructive) { confirmDelete = true }
                    .disabled(busy)
            }
        }
    }

    private func skipRow(_ nextKey: String?, now: Date) -> some View {
        let day = nextKey.map { DeviceAlarm.friendlyDateKey($0, now: now) }
        return HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Skip once").noctis(.label)
                Text(day.map { "Stays quiet \($0), then carries on as set." } ?? "There is no next ring to skip.")
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityHidden(true)
            Toggle(day.map { "Skip once, \($0)" } ?? "Skip once", isOn: Binding(
                get: { nextKey != nil && alarm.omit == nextKey },
                set: { skip in alarm.omit = skip ? nextKey : nil }
            ))
            .toggleStyle(LampToggle())
            .disabled(nextKey == nil)
        }
    }

    // MARK: The button

    private var saveTitle: String {
        if conflictState != nil { return "Retry save on NOCTIS" }
        if saveError != nil { return "Try again" }
        return isNew ? "Set on NOCTIS" : "Save on NOCTIS"
    }

    private var bar: some View {
        SheetBar {
            if let saveError {
                Text(staleWarning ? "\(saveError) Retry when NOCTIS answers." : saveError)
                    .font(.footnote).foregroundStyle(Ink.red)
                    .fixedSize(horizontal: false, vertical: true)
            } else if conflictState != nil {
                Text("Review the clock’s changes above before retrying.").font(.footnote)
                    .fixedSize(horizontal: false, vertical: true)
            }
            StageButton(title: saveTitle, busy: busy) {
                Task { await run(.save(alarm)) }
            }
        }
        .animation(Pace.state, value: saveError)
    }

    // MARK: When NOCTIS has something else

    private func conflictBanner(_ conflict: ConflictBanner) -> some View {
        Tile(selected: true) {
            VStack(alignment: .leading, spacing: 10) {
                Text("NOCTIS has a different version").noctis(.headline, .accent)
                Text(conflict.message + " Your unsaved edits are still here below.")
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
        SmallPill(title: "Keep my edits", prominent: true, busy: busy) {
            Task { await run(.save(alarm)) }
        }
        if let latest = latestAlarmVersion(alarm.id) {
            SmallPill(title: "Use NOCTIS version") { use(latest) }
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
        if !isNew, conflictState == nil, latestAlarmVersion(original.id) != original {
            conflictState = ConflictBanner(message: "This alarm changed while you were editing.", revision: nil,
                                           serverSummary: "Review the clock’s version or retry with your edits.")
            Haptics.warning()
            return
        }
        busy = true
        saveError = nil
        staleWarning = false
        let outcome = await commit(result)
        busy = false
        switch outcome {
        case .saved:
            conflictState = nil
            dismiss()
        case .conflict(let latest, let revision, let message):
            let updatedMatch = latest.first(where: { $0.id == alarm.id })
            let summary = updatedMatch.map {
                "NOCTIS now has \(Self.time($0)) (\($0.daysText)) at revision \(revision.map(String.init) ?? "latest")."
            } ?? "Refreshed \(latest.count) alarms from NOCTIS (revision \(revision.map(String.init) ?? "latest"))."
            conflictState = ConflictBanner(message: message, revision: revision, serverSummary: summary)
        case .failed(let message, let staleConnection):
            saveError = message
            staleWarning = staleConnection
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
        LabeledSection("Volume", trailing: volume.map { "\($0)%" } ?? "Set on NOCTIS") {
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
