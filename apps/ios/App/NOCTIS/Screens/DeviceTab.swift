import SwiftUI
import NoctisCore

/// The clock itself: how it is and when it next rings, its alarms, and one row for each thing about it that can be changed,
/// showing the choice as it is now. Before it is linked, the page asks for the code NOCTIS reads out.
struct DeviceTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.activePage) private var active
    /// The pages opened inside this tab: how it talks, and calendar and email.
    @Binding var path: [MainTab]

    @State private var flow = LinkFlow()
    @Environment(\.noctisActions) private var actions
    @State private var software = false
    /// The moment after linking, and whether it ended with wanting an alarm: the editor opens once the moment has gone.
    @State private var justLinked = false
    @State private var wantsAlarm = false
    @FocusState private var codeFocus: Bool

    /// Asking for the code (or just done with it), rather than showing how NOCTIS is.
    private var isLinking: Bool { !model.linked || flow.celebrating }

    var body: some View {
        NavigationStack(path: $path) {
            page
                .environment(\.activePage, active && !software)
                .navigationDestination(for: MainTab.self) { page in
                    switch page {
                    case .assistant: AssistantTab(pushed: true)
                    default: ConnectionsTab(pushed: true)
                    }
                }
                .navigationDestination(isPresented: $software) { SoftwarePage() }
        }
        .sheet(isPresented: $justLinked, onDismiss: openFirstAlarm) {
            LinkedMoment {
                wantsAlarm = true
                justLinked = false
            }
        }
    }

    private var page: some View {
        StagePage(title: model.boardName, mood: stageMood, active: active && !software) {
            panel
        } details: {
            if model.linked {
                AlarmsSection().arrives(1)
                VStack(alignment: .leading, spacing: 14) {
                    if model.hasPendingChanges { PendingNote().transition(.opacity) }
                    rows
                }
                .animation(Pace.state, value: model.hasPendingChanges)
                .arrives(2)
            }
        }
    }

    private func openFirstAlarm() {
        guard wantsAlarm else { return }
        wantsAlarm = false
        actions.editAlarm(nil)
    }

    private var stageMood: StageMood {
        if isLinking { return flow.celebrating ? .happy : .look(x: 0, y: -0.5) }
        if model.reach == .offline { return .sad }
        if model.eyesAsleep { return .sleepy }
        return .open
    }

    // MARK: The card under NOCTIS

    @ViewBuilder private var panel: some View {
        if isLinking {
            StagePanel(flow.celebrating ? "Linked." : "Link NOCTIS.", soft: flow.celebrating ? "Say hello." : "Enter the code it reads aloud.") {
                VStack(alignment: .leading, spacing: 14) {
                    if let note = model.reachNote, !flow.celebrating { Notice(text: note, kind: .info) }
                    LinkPanel(flow: flow, focus: $codeFocus, showsHeading: false) { justLinked = true }
                    LinkButton(flow: flow)
                }
                .padding(.horizontal, 16)
            }
        } else {
            ClockPanel().arrives(0)
        }
    }

    // MARK: Everything about it, one tap away

    private var rows: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                NavigationLink(value: MainTab.assistant) {
                    SettingsRow(symbol: "waveform", title: "Voice and personality", detail: model.talkingSummary) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                NavigationLink(value: MainTab.connections) {
                    SettingsRow(symbol: "calendar", title: "Calendar, email and weather", detail: model.connectionSummary) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                Button { software = true } label: {
                    SettingsRow(symbol: "arrow.down.circle", title: "Software", detail: model.softwareSummary,
                                lit: model.firmware?.updateReady == true) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                Button(action: actions.profile) {
                    SettingsRow(symbol: "gearshape", title: "Settings", detail: "Account, privacy and help") { Chevron() }
                }
                .buttonStyle(RowPressStyle())
            }
        }
    }
}

/// How the clock is in one line, the next time it rings in big numbers, and the one thing to do.
private struct ClockPanel: View {
    @Environment(AppModel.self) private var model
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.noctisActions) private var actions

    private var out: Bool { model.reach == .offline || model.remote?.boardOffline == true }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            StatusLine(onNight: true)
            TimelineView(.everyMinute) { tick in nextAlarm(at: adjustNow(tick.date)) }
            if out, let note = model.reachNote {
                Text(note).noctis(.small, .nightSecondary).fixedSize(horizontal: false, vertical: true)
            }
            // The button brings a margin of its own, so it goes nearly to the edges of the glass.
            mainButton.padding(.horizontal, -18)
        }
        .padding(.horizontal, 22)
        .padding(.top, 18)
        .padding(.bottom, 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .stageGlass(RoundedRectangle(cornerRadius: 32, style: .continuous))
        .environment(\.colorScheme, .dark)
        .animation(Pace.page, value: out)
        .animation(Pace.page, value: model.alarms)
    }

    @ViewBuilder private func nextAlarm(at now: Date) -> some View {
        if let next = model.nextDisplayedAlarm(at: now) {
            let known = model.clockAnswers && model.alarms != nil
            Button { actions.editAlarm(next.alarm) } label: {
                NextRing(at: next.at, now: now, known: known)
            }
            .buttonStyle(RowPressStyle())
            .disabled(!known)
            .accessibilityElement(children: .combine)
            .accessibilityHint(known ? "Opens this alarm" : "")
        } else if model.displayedAlarms != nil {
            VStack(alignment: .leading, spacing: 4) {
                Text("Nothing set to ring").font(.title2.weight(.medium)).foregroundStyle(.white)
                Text("NOCTIS lets you sleep in.").noctis(.small, .nightSecondary)
            }
            .accessibilityElement(children: .combine)
        } else if model.reach == .checking {
            HStack(spacing: 12) {
                EyesLoader(width: 44, color: Brand.cream)
                Text("Asking NOCTIS for its alarms").noctis(.small, .nightSecondary)
            }
            .accessibilityElement(children: .combine)
        }
    }

    @ViewBuilder private var mainButton: some View {
        if out {
            StageButton(title: "Reconnect", busy: model.isRefreshing) { model.refresh(force: true) }
        } else if let alarms = model.alarms {
            StageButton(title: "Add alarm", icon: "plus") { actions.editAlarm(nil) }
                .disabled(alarms.count >= DeviceAlarm.limit || model.reach != .online)
        }
    }
}

/// The next time NOCTIS rings: the day over it, the time big, how long until then under it.
private struct NextRing: View {
    let at: Date
    let now: Date
    /// False when this is only what the phone last heard.
    let known: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 0) {
                Text(known ? "Next alarm" : "Last known alarm")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(Brand.dawn)
                Text(at.formatted(date: .omitted, time: .shortened))
                    .font(.sora(52, .light))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .contentTransition(.numericText())
                    .animation(Pace.settle, value: at)
                Text(caption)
                    .noctis(.small, .nightSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            if known { Chevron() }
        }
        .contentShape(Rectangle())
    }

    private var caption: String {
        let day = StageWords.day(of: at, from: now)
        return known ? day + " · rings " + StageWords.until(at.timeIntervalSince(now)) : day
    }
}
