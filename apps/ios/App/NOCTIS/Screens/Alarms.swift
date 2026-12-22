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
    @State private var failedList: [DeviceAlarm]?
    @State private var deleting: DeviceAlarm?
    /// Counts the changes NOCTIS has confirmed, and is true for a moment after each.
    @State private var confirmations = 0
    @State private var justConfirmed = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    struct Editing: Identifiable {
        var alarm: DeviceAlarm
        let isNew: Bool
        var id: String { alarm.id }
    }

    private var saving: Bool { model.isSavingAlarms || draft != nil }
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
                        VStack(alignment: .leading, spacing: 8) {
                            Notice(text: inlineFeedback, kind: .error)
                            if let retryList = failedList {
                                SmallPill(title: "Try again") {
                                    Task { await send(retryList) }
                                }
                            }
                        }
                    }
                    if list.isEmpty {
                        Tile(padding: 0) {
                            RowItem(glyph: .moon, title: "No alarms yet", detail: "Add one and NOCTIS wakes you gently, with sound and vibration. Your phone can stay on silent.")
                        }
                        .transition(.opacity)
                    } else {
                        rows
                    }
                    if list.count >= DeviceAlarm.limit {
                        Footnote("All alarm slots are in use. Edit or delete one to add another.")
                    }
                    if saving || justConfirmed { SaveLine(saving: saving).transition(.opacity) }
                    Footnote("Times follow the clock on NOCTIS. Hold an alarm to skip or delete it.")
                }
                .disabled(model.isSavingAlarms || model.reach != .online || model.remote?.boardOffline == true || model.alarms == nil)
                .animation(reduceMotion ? Pace.state : Pace.settle, value: list)
                .animation(Pace.page, value: inlineFeedback)
                .animation(Pace.state, value: saving)
            }
        }
        .confirmationDialog("Delete this alarm?", isPresented: asksToDelete, titleVisibility: .visible, presenting: deleting) { alarm in
            Button("Delete", role: .destructive) { change(alarm) { $0.removeAll { $0.id == alarm.id } } }
            Button("Cancel", role: .cancel) {}
        } message: { alarm in
            Text("\(AlarmSheet.time(alarm)), \(AlarmFace.days(alarm, now: adjustNow(Date())))")
        }
        .task(id: confirmations) {
            guard confirmations > 0 else { return }
            try? await Task.sleep(for: .seconds(2.6))
            guard !Task.isCancelled else { return }
            withAnimation(Pace.page) { justConfirmed = false }
        }
        .onChange(of: editing?.id) { _, id in if id != nil { Haptics.bloom() } }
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

    private var rows: some View {
        let now = adjustNow(Date())
        return VStack(spacing: 10) {
            ForEach(list) { alarm in
                AlarmRow(alarm: alarm, now: now, isOn: binding(for: alarm)) {
                    editing = Editing(alarm: alarm, isNew: false)
                }
                .contextMenu { menu(alarm, now: now) }
                .transition(reduceMotion ? AnyTransition.opacity : AnyTransition.scale(scale: 0.9).combined(with: .opacity))
            }
        }
    }

    @ViewBuilder private func menu(_ alarm: DeviceAlarm, now: Date) -> some View {
        // Nothing here while a change is on its way: the next one must start from what NOCTIS confirms.
        let waiting = saving
        Button { editing = Editing(alarm: alarm, isNew: false) } label: { Label("Edit", systemImage: "slider.horizontal.3") }
            .disabled(waiting)
        if alarm.on, let key = alarm.nextOccurrenceDateKey(after: now) {
            let skipped = alarm.omit == key
            let day = DeviceAlarm.friendlyDateKey(key, now: now)
            Button {
                change(alarm) { list in
                    if let i = list.firstIndex(where: { $0.id == alarm.id }) { list[i].omit = skipped ? nil : key }
                }
            } label: {
                Label(skipped ? "Ring \(day) after all" : "Skip \(day)", systemImage: skipped ? "bell" : "forward.end")
            }
            .disabled(waiting)
        }
        Button(role: .destructive) { deleting = alarm } label: { Label("Delete", systemImage: "trash") }
            .disabled(waiting)
    }

    private var asksToDelete: Binding<Bool> {
        Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } })
    }

    /// One change from the menu, made to the list NOCTIS last confirmed and sent the same safe way as every other.
    private func change(_ alarm: DeviceAlarm, _ edit: (inout [DeviceAlarm]) -> Void) {
        guard !saving, var next = model.alarms, next.contains(alarm) else {
            inlineFeedback = "The alarm list changed. Check it before trying again."
            failedList = nil
            Haptics.warning()
            return
        }
        Haptics.selection()
        edit(&next)
        let wanted = next
        Task {
            if case .saved = await send(wanted) { Haptics.success() }
        }
    }

    private func binding(for alarm: DeviceAlarm) -> Binding<Bool> {
        Binding(
            get: { alarm.on },
            set: { on in
                let confirmed = model.alarms
                var next = list
                guard let i = next.firstIndex(where: { $0.id == alarm.id }) else { return }
                next[i].on = on
                draft = next
                saveTask?.cancel()
                saveTask = Task {
                    try? await Task.sleep(for: .milliseconds(350))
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
        failedList = nil
        let outcome = await model.saveAlarmsWithOutcome(next)
        if draft == next { draft = nil }
        switch outcome {
        case .saved:
            failedList = nil
            justConfirmed = true
            confirmations += 1
        case .conflict(_, _, let message):
            inlineFeedback = message
            failedList = nil
            Haptics.warning()
        case .failed(let message, _):
            inlineFeedback = message
            failedList = next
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

/// What is happening to a change: on its way with NOCTIS's eyes, then a tick once NOCTIS has sent it back.
private struct SaveLine: View {
    let saving: Bool

    var body: some View {
        ZStack(alignment: .leading) {
            if saving {
                HStack(spacing: 10) {
                    EyesLoader(width: 34)
                    Text("Saving on NOCTIS").noctis(.small, .secondary)
                }
                .transition(.opacity)
                .accessibilityElement(children: .combine)
            } else {
                Confirmed().transition(.opacity)
            }
        }
    }

    private struct Confirmed: View {
        @Environment(\.accessibilityReduceMotion) private var reduceMotion
        @State private var drawn: CGFloat = 0

        var body: some View {
            HStack(spacing: 10) {
                DrawnTick(drawn: drawn)
                    .stroke(Brand.dawn, style: StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .frame(width: 15, height: 11)
                    .frame(width: 34, height: 17)
                    .accessibilityHidden(true)
                Text("Confirmed by NOCTIS").noctis(.small, .secondary)
            }
            .accessibilityElement(children: .combine)
            .onAppear {
                if reduceMotion { drawn = 1 } else { withAnimation(.easeOut(duration: 0.36)) { drawn = 1 } }
            }
        }
    }
}

/// One alarm: a slice of its sky, its time, its days, its sound and a switch. It dims when it is off.
private struct AlarmRow: View {
    let alarm: DeviceAlarm
    let now: Date
    @Binding var isOn: Bool
    let edit: () -> Void

    @Environment(StageState.self) private var stage: StageState?
    @Environment(\.dynamicTypeSize) private var typeSize

    private var soundName: String { alarm.toneDisplayName ?? "Sound set on NOCTIS" }
    private var days: String { AlarmFace.days(alarm, now: now) }

    private var detail: String {
        alarm.window > 0 ? "\(soundName) · up to \(alarm.window) min early" : soundName
    }

    private var skipped: String? {
        guard alarm.on, let omit = alarm.omit, omit == alarm.nextOccurrenceDateKey(after: now) else { return nil }
        return "Skipped \(DeviceAlarm.friendlyDateKey(omit, now: now))"
    }

    var body: some View {
        Tile(padding: 0) {
            HStack(spacing: 14) {
                Button(action: edit) { words }
                    .buttonStyle(RowPressStyle())
                    .accessibilityLabel(spoken)
                    .accessibilityHint("Edits the alarm")
                Toggle("Alarm at \(AlarmSheet.time(alarm))", isOn: $isOn)
                    .toggleStyle(LampToggle())
            }
            .padding(.vertical, 14)
            .padding(.leading, 35)
            .padding(.trailing, 12)
            .overlay(alignment: .leading) { slice.padding(.vertical, 14).padding(.leading, 14) }
        }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: Metric.cardRadius, style: .continuous))
        .animation(Pace.page, value: alarm.on)
    }

    private var spoken: String {
        let base = "\(AlarmSheet.time(alarm)), \(days). \(alarm.windowText). \(soundName)"
        return skipped.map { "\(base). \($0)" } ?? base
    }

    /// The sky at that time, as thin as the edge of a curtain.
    private var slice: some View {
        Capsule()
            .fill(LinearGradient(colors: AlarmFace.sky(hour: alarm.hour, minute: alarm.minute, now: now, stage: stage),
                                 startPoint: .top, endPoint: .bottom))
            .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5))
            .frame(width: 7)
            .saturation(alarm.on ? 1 : 0.15)
            .opacity(alarm.on ? 1 : 0.45)
            .accessibilityHidden(true)
    }

    private var words: some View {
        VStack(alignment: .leading, spacing: 5) {
            time
            dayLine
            Text(detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
            if let skipped { Text(skipped).noctis(.small, .accent) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
    }

    private var time: some View {
        let parts = AlarmCelebration.parts(alarm)
        return HStack(alignment: .firstTextBaseline, spacing: 5) {
            Text(parts.time)
                .font(.sora(46, .light, relativeTo: .largeTitle))
                .monospacedDigit()
                .contentTransition(.numericText())
            if let suffix = parts.suffix { Text(suffix).font(.sora(16, .regular, relativeTo: .headline)) }
        }
        .lineLimit(1)
        .minimumScaleFactor(0.4)
        .foregroundStyle(alarm.on ? Ink.primary : Ink.secondary)
    }

    private var dayLine: some View {
        HStack(spacing: 8) {
            if !alarm.days.isEmpty && !typeSize.isAccessibilitySize {
                HStack(spacing: 4) {
                    ForEach(1...7, id: \.self) { d in dot(alarm.days.contains(d)) }
                }
                .accessibilityHidden(true)
            }
            Text(days)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(alarm.on ? Ink.primary : Ink.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func dot(_ rings: Bool) -> some View {
        Circle()
            .fill(rings ? (alarm.on ? Brand.dawn : Ink.secondary) : Color.white.opacity(0.18))
            .frame(width: 6, height: 6)
    }
}
