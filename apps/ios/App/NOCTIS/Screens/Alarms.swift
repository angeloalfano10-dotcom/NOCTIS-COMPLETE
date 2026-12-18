import SwiftUI
import NoctisCore

/// The alarms stored on NOCTIS. Changes send the full list with the latest confirmed revision.
struct AlarmsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow

    @State private var editing: Editing?
    @State private var draft: [DeviceAlarm]?
    @State private var saveTask: Task<Void, Never>?
    @State private var inlineFeedback: String?

    struct Editing: Identifiable {
        var alarm: DeviceAlarm
        let isNew: Bool
        var id: String { alarm.id }
    }

    private var list: [DeviceAlarm] { draft ?? model.displayedAlarms ?? [] }

    var body: some View {
        LabeledSection("Alarms", trailing: confirmedBadge, detail: "Set on NOCTIS. Rings even if your phone is off.") {
            if model.displayedAlarms == nil {
                Tile(padding: 0) {
                    if model.remote?.boardOffline == true {
                        RowItem(glyph: .moon, title: "Alarms aren’t loaded", detail: Say.noAnswer)
                    } else {
                        RowItem(glyph: .moon, title: "Alarms aren’t loaded yet",
                                detail: "Pull down to try again, or swipe up on NOCTIS’s face to set one there.")
                    }
                }
                SmallPill(title: "Refresh alarms") { model.refresh(force: true) }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    if let inlineFeedback {
                        Notice(text: inlineFeedback, kind: .error)
                    }
                    if list.isEmpty {
                        Tile(padding: 0) {
                            RowItem(glyph: .moon, title: "No alarms yet", detail: "Add one and NOCTIS wakes you gently, with sound and vibration. Your phone can stay on silent.")
                        }
                    } else {
                        Tile(padding: 0) {
                            VStack(spacing: 0) {
                                ForEach(Array(list.enumerated()), id: \.element.id) { index, alarm in
                                    if index > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                                    AlarmRow(alarm: alarm, now: adjustNow(Date()), isOn: binding(for: alarm)) {
                                        editing = Editing(alarm: alarm, isNew: false)
                                    }
                                }
                            }
                        }
                    }
                    if list.count >= DeviceAlarm.limit {
                        Footnote("All alarm slots are in use. Edit or delete one to add another.")
                    }
                    if model.isSavingAlarms || draft != nil {
                        HStack(spacing: 10) {
                            EyesLoader(width: 34)
                            Text("Saving on NOCTIS").noctis(.small, .secondary)
                        }
                        .accessibilityElement(children: .combine)
                    }
                    Footnote("Times follow the clock on NOCTIS.")
                }
                .disabled(model.isSavingAlarms || model.reach != .online || model.remote?.boardOffline == true || model.alarms == nil)
                .animation(Pace.page, value: list)
            }
        }
        .sheet(item: $editing) { e in
            AlarmSheet(
                alarm: e.alarm,
                isNew: e.isNew,
                capabilities: model.remote?.capabilities ?? AlarmCapabilities(),
                commit: { result in
                    await commitEdit(result, editingID: e.id)
                },
                latestAlarmVersion: { id in
                    model.alarms?.first(where: { $0.id == id })
                }
            )
        }
    }

    private var confirmedBadge: String? {
        guard let confirmedAt = model.alarmsConfirmedAt else { return nil }
        let time = confirmedAt.formatted(date: .omitted, time: .shortened)
        return "Last checked \(time)"
    }

    private func binding(for alarm: DeviceAlarm) -> Binding<Bool> {
        Binding(
            get: { alarm.on },
            set: { on in
                let confirmed = model.alarms
                var next = list
                guard let i = next.firstIndex(where: { $0.id == alarm.id }) else { return }
                next[i].on = on
                if on, next[i].date != nil, next[i].next(after: adjustNow(Date())) == nil {
                    inlineFeedback = "Edit this alarm and choose a future date before enabling it."
                    return
                }
                draft = next
                Haptics.selection()
                saveTask?.cancel()
                saveTask = Task {
                    try? await Task.sleep(for: .milliseconds(600))
                    guard !Task.isCancelled else { return }
                    guard model.alarms == confirmed else {
                        draft = nil
                        inlineFeedback = "The alarm list changed. Check it before trying again."
                        return
                    }
                    let outcome = await send(next)
                    if case .saved = outcome { if on { AlarmCelebration.shared.show(next[i]) } else { Haptics.success() } }
                }
            })
    }

    func commitEdit(_ result: AlarmSheet.Result, editingID: String) async -> AlarmSaveOutcome {
        // Build against the latest confirmed model list so a retry after revision conflict merges cleanly.
        var base = model.alarms ?? list
        switch result {
        case .save(let edited):
            if let i = base.firstIndex(where: { $0.id == edited.id }) {
                base[i] = edited
            } else {
                guard base.count < DeviceAlarm.limit else {
                    return .failed(message: "All \(DeviceAlarm.limit) alarm slots on NOCTIS are full.", staleConnection: false)
                }
                base.append(edited)
            }
            base.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        case .delete(let id):
            base.removeAll { $0.id == id }
        }
        let outcome = await send(base)
        if case .saved = outcome {
            if case .save(let edited) = result, edited.on { AlarmCelebration.shared.show(edited) } else { Haptics.success() }
        }
        return outcome
    }

    @discardableResult
    private func send(_ next: [DeviceAlarm]) async -> AlarmSaveOutcome {
        draft = next
        inlineFeedback = nil
        let outcome = await model.saveAlarmsWithOutcome(next)
        if draft == next { draft = nil }
        switch outcome {
        case .saved:
            break
        case .conflict(_, _, let message):
            inlineFeedback = message
            Haptics.warning()
        case .failed(let message, _):
            inlineFeedback = message
            Haptics.warning()
        }
        return outcome
    }
}

/// Shared coordinator helper so Tonight (#02) and Alarms (#12) both edit against the same model list and capabilities.
enum AlarmCoordinator {
    @MainActor
    static func commit(_ result: AlarmSheet.Result, on model: AppModel) async -> AlarmSaveOutcome {
        var next = model.alarms ?? []
        switch result {
        case .save(let edited):
            if let i = next.firstIndex(where: { $0.id == edited.id }) {
                next[i] = edited
            } else {
                guard next.count < DeviceAlarm.limit else {
                    return .failed(message: "All \(DeviceAlarm.limit) alarm slots on NOCTIS are full.", staleConnection: false)
                }
                next.append(edited)
            }
            next.sort { ($0.hour, $0.minute) < ($1.hour, $1.minute) }
        case .delete(let id):
            next.removeAll { $0.id == id }
        }
        let outcome = await model.saveAlarmsWithOutcome(next)
        switch outcome {
        case .saved:
            // The celebration brings its own haptic, timed with the tick.
            if case .save(let edited) = result, edited.on { AlarmCelebration.shared.show(edited) } else { Haptics.success() }
        case .conflict, .failed: Haptics.warning()
        }
        return outcome
    }
}

/// One alarm row showing time, days/date, window, sunrise glow, tone, and skip-once badge.
private struct AlarmRow: View {
    let alarm: DeviceAlarm
    let now: Date
    @Binding var isOn: Bool
    let edit: () -> Void

    private var soundName: String {
        guard let tone = alarm.tone, DeviceAlarm.tones.indices.contains(tone) else { return "Sound set on NOCTIS" }
        return DeviceAlarm.tones[tone]
    }

    private var detailLine: String {
        var parts = [alarm.daysText]
        if alarm.window > 0 { parts.append("window \(alarm.window) min") }
        let glow = alarm.sunrise ?? 10
        parts.append(glow > 0 ? "screen glow \(glow) min" : "screen glow off")
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(spacing: 12) {
            Button(action: edit) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(AlarmSheet.time(alarm))
                        .font(.system(.largeTitle, design: .rounded, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(alarm.on ? Ink.primary : Ink.secondary)
                    Label(soundName, systemImage: "speaker.wave.2")
                        .noctis(.small, .secondary)
                    if let omit = alarm.omit {
                        Text("Skipped for \(Self.formatKey(omit))")
                            .noctis(.small, .accent)
                    }
                    Text(detailLine)
                        .noctis(.small, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(RowPressStyle())
            .accessibilityLabel("\(AlarmSheet.time(alarm)), \(alarm.daysText). \(alarm.windowText). \(soundName)")
            .accessibilityHint("Edits the alarm")
            Toggle("On", isOn: $isOn)
                .sensoryFeedback(.selection, trigger: isOn)
                .labelsHidden()
                .tint(Ink.accent)
                .accessibilityLabel("Alarm at \(AlarmSheet.time(alarm))")
        }
        .padding(.vertical, 10)
        .padding(.horizontal, Metric.rowPadding)
    }

    private static func formatKey(_ key: String) -> String {
        guard key.count == 8 else { return key }
        return "\(key.prefix(4))-\(key.dropFirst(4).prefix(2))-\(key.suffix(2))"
    }
}

/// Visual alarm editor (#12): time, repeat/one-off date, wake window, sunrise, tone, skip-once, timeline, and conflict handling.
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
    @State private var time: Date
    @State private var scheduleMode: ScheduleMode
    @State private var oneOffDate: Date
    @State private var repeatDays: [Int]?
    @State private var retryDelete = false
    @State private var busy = false
    @State private var saveError: String?
    @State private var staleWarning = false
    @State private var conflictState: ConflictBanner?
    @State private var canKeepClockTone: Bool
    @State private var confirmDelete = false
    @State private var confirmDiscard = false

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
        let initialTime = cal.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: now) ?? now
        _time = State(initialValue: initialTime)
        let isOneOff = alarm.days.isEmpty && alarm.date != nil
        _scheduleMode = State(initialValue: isOneOff ? .oneOff : .repeating)
        _oneOffDate = State(initialValue: alarm.oneOffDate(calendar: cal) ?? (cal.date(byAdding: .day, value: 1, to: now) ?? now))
        _conflictState = State(initialValue: initialConflictMessage.map {
            ConflictBanner(message: $0, revision: nil, serverSummary: "Latest alarm list loaded from NOCTIS.")
        })
    }

    static func time(_ a: DeviceAlarm) -> String {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = a.resolvedCalendar().timeZone
        return (a.resolvedCalendar().date(bySettingHour: a.hour, minute: a.minute, second: 0, of: Date()) ?? Date()).formatted(style)
    }

    var body: some View {
        let now = adjustNow(Date())
        let timeline = AlarmTimeline.build(for: alarm, after: now)
        let nextKey = alarm.nextOccurrenceDateKey(after: now)

        SheetPage(title: isNew ? "New alarm" : "Edit alarm", onClose: {
            if alarm == original { dismiss() } else { confirmDiscard = true }
        }) {
            if let conflictState {
                conflictBanner(conflictState)
            }
            Toggle("Alarm enabled", isOn: $alarm.on)
            if let zone = alarm.zone, zone != TimeZone.current.identifier {
                Text("Clock time · " + zone).noctis(.small, .secondary)
            }
            DatePicker("Time", selection: $time, displayedComponents: .hourAndMinute)
                .datePickerStyle(.wheel)
                .labelsHidden()
                .frame(maxWidth: .infinity)
                .onChange(of: time) { _, t in
                    let c = alarm.resolvedCalendar().dateComponents([.hour, .minute], from: t)
                    alarm.hour = c.hour ?? alarm.hour
                    alarm.minute = c.minute ?? alarm.minute
                    syncOneOffDateKeyIfNeeded()
                }

            DisclosureGroup("Morning timeline") {
                AlarmTimelineView(timeline: timeline)
            }.frame(minHeight: 44)

            LabeledSection("Schedule", trailing: alarm.daysText) {
                VStack(alignment: .leading, spacing: 12) {
                    Segmented(items: ["Repeat", "One date"], selection: Binding(
                        get: { scheduleMode.rawValue },
                        set: { raw in
                            let mode = ScheduleMode(rawValue: raw) ?? .repeating
                            guard mode != scheduleMode else { return }
                            scheduleMode = mode
                            alarm.omit = nil
                            if mode == .oneOff {
                                repeatDays = alarm.days
                                alarm.setOneOffDate(oneOffDate)
                            } else {
                                alarm.date = nil
                                alarm.days = repeatDays ?? [1, 2, 3, 4, 5]
                            }
                        }
                    ), title: "Schedule mode")

                    if scheduleMode == .repeating {
                        DayPicker(days: $alarm.days)
                    } else {
                        DatePicker(
                            "Alarm date",
                            selection: Binding(
                                get: { oneOffDate },
                                set: { picked in
                                    oneOffDate = picked
                                    alarm.setOneOffDate(picked)
                                }
                            ),
                            in: min(oneOffDate, alarm.resolvedCalendar().startOfDay(for: now))...,
                            displayedComponents: .date
                        )
                        .datePickerStyle(.compact)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 10)
                        .background(Ink.card, in: RoundedRectangle(cornerRadius: Metric.fieldRadius, style: .continuous))
                    }
                }
            }

            LabeledSection("Wake window") {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(items: DeviceAlarm.windows.map { $0 == 0 ? "Off" : "\($0) min" }, selection: windowIndex,
                              title: "Wake window")
                    Footnote(alarm.window == 0
                             ? "NOCTIS rings at the exact alarm time."
                             : "During a tracked night, NOCTIS may ring up to \(alarm.window) minutes early based on room sound.")
                }
            }

            LabeledSection("Screen glow") {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(items: ["Off", "5 min", "10 min", "20 min"], selection: Binding(
                        get: { DeviceAlarm.lights.firstIndex(of: alarm.sunrise ?? 10) ?? 2 },
                        set: { alarm.sunrise = DeviceAlarm.lights[$0] }
                    ), title: "Screen glow")
                    Footnote((alarm.sunrise ?? 10) == 0
                             ? "The screen stays dark until it rings."
                             : "NOCTIS’s screen warms up \(alarm.sunrise ?? 10) min before your latest ring. The sound and vibration do the waking.")
                }
            }

            LabeledSection("Tone & device controls") {
                VStack(alignment: .leading, spacing: 12) {
                    AlarmTonePicker(tone: $alarm.tone, canKeepClockTone: canKeepClockTone)

                    if capabilities.supportsVolume {
                        Tile {
                            VStack(alignment: .leading, spacing: 8) {
                                let vol = alarm.volume ?? 70
                                HStack {
                                    Text("Alarm volume").noctis(.label)
                                    Spacer()
                                    Text("\(vol)%").noctis(.small, .secondary, tabular: true)
                                }
                                Slider(
                                    value: Binding(
                                        get: { Double(alarm.volume ?? 70) },
                                        set: { alarm.volume = Int($0.rounded()) }
                                    ),
                                    in: 10...100,
                                    step: 5
                                )
                                .tint(Ink.accent)
                            }
                        }
                    } else {
                        Tile(padding: 0) {
                            RowItem(glyph: .info, glyphTint: Ink.secondary, title: "Volume controlled on NOCTIS",
                                    detail: "This firmware does not report remote volume control.")
                        }
                    }
                }
            }

            if (scheduleMode == .repeating && nextKey != nil) || alarm.omit != nil {
                LabeledSection("Skip next occurrence") {
                    Tile {
                        Toggle(isOn: Binding(
                            get: { alarm.omit != nil },
                            set: { skip in
                                alarm.omit = skip ? nextKey : nil
                            }
                        )) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("Skip once").noctis(.label)
                                Text((alarm.omit ?? nextKey).map { "Skip \($0) without removing this alarm." } ?? "Enable the alarm to choose an occurrence to skip.")
                                    .noctis(.small, .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        .tint(Ink.accent)
                        .disabled(nextKey == nil && alarm.omit == nil)
                    }
                }
            }

            if !isNew {
                PillButton(title: "Delete alarm", kind: .destructive) { confirmDelete = true }
            }
        } bar: {
            SheetBar {
                if let saveError {
                    Text(staleWarning ? "\(saveError) Retry when NOCTIS answers." : saveError)
                        .font(.footnote).foregroundStyle(Ink.red)
                } else if conflictState != nil {
                    Text("Review the clock’s changes above before retrying.").font(.footnote)
                }
                StageButton(title: retryDelete ? "Retry delete…" : conflictState != nil ? "Retry save on NOCTIS" : (isNew ? "Set on NOCTIS" : "Save on NOCTIS"), busy: busy) {
                    if retryDelete { confirmDelete = true }
                    else { Task { await run(.save(alarm)) } }
                }
                if retryDelete {
                    Button("Keep editing") { retryDelete = false; saveError = nil }
                }
            }
        }
        .environment(\.timeZone, alarm.resolvedCalendar().timeZone)
        .disabled(busy)
        .interactiveDismissDisabled(busy || alarm != original)
        .confirmationDialog("Discard alarm changes?", isPresented: $confirmDiscard, titleVisibility: .visible) {
            Button("Discard changes", role: .destructive) { dismiss() }
            Button("Keep editing", role: .cancel) {}
        }
        .confirmationDialog("Delete this alarm?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete", role: .destructive) { Task { await run(.delete(alarm.id)) } }
            Button("Cancel", role: .cancel) {}
        }
    }

    @ViewBuilder
    private func conflictBanner(_ conflict: ConflictBanner) -> some View {
        Tile(selected: true) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Revision conflict").noctis(.headline, .accent)
                Text(conflict.message + " Your unsaved edits remain intact below.")
                    .noctis(.small, .primary)
                    .fixedSize(horizontal: false, vertical: true)
                Text(conflict.serverSummary)
                    .noctis(.footnote, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 10) {

                    if let latest = latestAlarmVersion(alarm.id) {
                        SmallPill(title: "Use NOCTIS version") {
                            repeatDays = nil
                            retryDelete = false
                            saveError = nil
                            original = latest
                            alarm = latest
                            canKeepClockTone = latest.tone == nil
                            let cal = latest.resolvedCalendar(.current)
                            time = cal.date(bySettingHour: latest.hour, minute: latest.minute, second: 0, of: Date()) ?? Date()
                            scheduleMode = (latest.days.isEmpty && latest.date != nil) ? .oneOff : .repeating
                            if let d = latest.oneOffDate(calendar: cal) { oneOffDate = d }
                            conflictState = nil
                        }
                    }
                }
            }
        }
    }

    private func syncOneOffDateKeyIfNeeded() {
        if scheduleMode == .oneOff {
            alarm.setOneOffDate(oneOffDate)
        }
    }

    private var windowIndex: Binding<Int> {
        Binding(
            get: { DeviceAlarm.windows.firstIndex(of: alarm.window) ?? 0 },
            set: { alarm.window = DeviceAlarm.windows[$0] })
    }

    private func run(_ result: Result) async {
        guard !busy else { return }
        saveError = nil
        staleWarning = false
        if case .delete = result { retryDelete = true } else { retryDelete = false }
        if !isNew, latestAlarmVersion(original.id) == nil {
            saveError = "This alarm is no longer available. Close the editor and refresh alarms."
            return
        }
        if case .save(let edited) = result, edited.on, edited.date != nil,
           edited.next(after: adjustNow(Date())) == nil {
            saveError = "Choose a future time and date and turn off Skip once for this alarm."
            return
        }
        if !isNew, conflictState == nil, latestAlarmVersion(original.id) != original {
            conflictState = ConflictBanner(message: "This alarm changed while you were editing.", revision: nil,
                                           serverSummary: "Review the clock’s version or retry with your edits.")
            return
        }
        busy = true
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

/// Visual timeline placing earliest wake, planned sunrise (when enabled), and latest ring on one axis.
struct AlarmTimelineView: View {
    let timeline: AlarmTimeline
    @Environment(\.timeZone) private var zone

    private var clockStyle: Date.FormatStyle {
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        style.timeZone = zone
        return style
    }

    var body: some View {
        Tile {
            VStack(alignment: .leading, spacing: 14) {
                GeometryReader { geo in
                    let w = max(24, geo.size.width - 16)
                    ZStack(alignment: .leading) {
                        Capsule()
                            .fill(Ink.fill)
                            .frame(height: 6)
                            .padding(.horizontal, 8)

                        // Active wake/sunrise span.
                        let startX = 8 + CGFloat(min(timeline.earliestFraction, timeline.sunriseFraction ?? timeline.earliestFraction)) * w
                        let endX = 8 + CGFloat(timeline.latestFraction) * w
                        Capsule()
                            .fill(LinearGradient(colors: Ink.sunriseColors, startPoint: .leading, endPoint: .trailing))
                            .frame(width: max(8, endX - startX), height: 6)
                            .offset(x: startX)

                        // Earliest wake marker.
                        Circle()
                            .fill(Ink.secondary)
                            .frame(width: 12, height: 12)
                            .offset(x: 2 + CGFloat(timeline.earliestFraction) * w)

                        // Planned sunrise marker (omitted when sunrise is Off).
                        if let sunriseFrac = timeline.sunriseFraction {
                            Circle()
                                .fill(Ink.lamp)
                                .frame(width: 12, height: 12)
                                .offset(x: 2 + CGFloat(sunriseFrac) * w)
                        }

                        // Latest ring marker.
                        Circle()
                            .fill(Ink.accent)
                            .frame(width: 14, height: 14)
                            .offset(x: 1 + CGFloat(timeline.latestFraction) * w)
                    }
                }
                .frame(height: 20)
                .accessibilityHidden(true)

                HStack(alignment: .top, spacing: 8) {
                    markerColumn(
                        title: timeline.earliestWake == timeline.latestRing ? "Ring window" : "Earliest wake",
                        value: timeline.earliestWake.formatted(clockStyle),
                        color: Ink.secondary
                    )
                    if let sunrise = timeline.plannedSunrise {
                        markerColumn(
                            title: "Screen glow",
                            value: sunrise.formatted(clockStyle),
                            color: Ink.lamp
                        )
                    } else {
                        markerColumn(
                            title: "Screen glow",
                            value: "Off",
                            color: Ink.tertiary
                        )
                    }
                    markerColumn(
                        title: "Latest ring",
                        value: timeline.latestRing.formatted(clockStyle),
                        color: Ink.accent
                    )
                }

                if timeline.crossesMidnight {
                    Text("Window begins the evening before and crosses midnight.")
                        .noctis(.footnote, .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
    }

    private func markerColumn(title: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 5) {
                Circle().fill(color).frame(width: 7, height: 7)
                Text(title).noctis(.footnote, .secondary)
            }
            Text(value).noctis(.small, .primary, tabular: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// The seven days as round buttons, Monday first. None picked means once.
private struct DayPicker: View {
    @Binding var days: [Int]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 8) {
            ForEach(1...7, id: \.self) { d in
                let on = days.contains(d)
                Button {
                    Haptics.selection()
                    if on { days.removeAll { $0 == d } } else { days = (days + [d]).sorted() }
                } label: {
                    Text(String(DeviceAlarm.shortDay(d).prefix(1)))
                        .noctis(.headline, on ? .onAccent : .primary)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(Circle().fill(on ? Ink.accent : Ink.fill))
                }
                .buttonStyle(PressStyle(scale: 0.92))
                .accessibilityLabel(Calendar.current.weekdaySymbols[d % 7])
                .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
            }
        }
        .animation(Pace.state, value: days)
    }
}
