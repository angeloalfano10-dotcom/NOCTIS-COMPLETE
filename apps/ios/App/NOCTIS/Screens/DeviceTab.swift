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
    /// "Try again" was tapped and NOCTIS still didn't answer.
    @State private var retried = false
    @State private var wifiHelp = false
    @State private var unlink = false
    /// Where a slider is while a finger holds it, before NOCTIS has confirmed it.
    @State private var volumeDraft: Double?
    @State private var brightnessDraft: Double?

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
        WorldPage(refresh: true) { height in
            ZStack(alignment: .top) {
                NoctisTouch()
                    .frame(height: Design.y(isLinking ? 250 : 180))
                    .padding(.top, Design.y(isLinking ? 90 : 60))
                VStack(alignment: .leading, spacing: isLinking ? 28 : 22) {
                    if isLinking { link } else { clock }
                }
                .padding(.horizontal, Metric.margin)
                .padding(.top, Design.y(isLinking ? 356 : 256))
                .padding(.bottom, 32)
                .animation(Pace.page, value: isLinking)
            }
            .frame(minHeight: height, alignment: .top)
            .underVeil()
        }
        .toolbar(.hidden, for: .navigationBar)
        .confirmationDialog("Unlink NOCTIS?", isPresented: $unlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await model.unlink() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your clock keeps its settings and alarms. You’ll need a new code to link again.") }
    }

    private func openFirstAlarm() {
        guard wantsAlarm else { return }
        wantsAlarm = false
        actions.editAlarm(nil)
    }

    // MARK: Before it is linked

    private var link: some View {
        VStack(alignment: .leading, spacing: 16) {
            SampleBanner(inline: true)
            StepWords(title: flow.celebrating ? "Linked." : "Link NOCTIS",
                      detail: flow.celebrating ? "Say hello." : "Two quick steps.")
            if let note = model.reachNote, !flow.celebrating { Notice(text: note, kind: .info) }
            if !flow.celebrating {
                step(1, "Hold NOCTIS’s face and say “Link my phone.” Keep holding while you talk.")
                step(2, "Type the six digits it reads out. A code works for 10 minutes.")
            }
            LinkCode(flow: flow, focus: $codeFocus) { justLinked = true }
            LinkButton(flow: flow)
            if !flow.celebrating { LookAround() }
            // Without a clock this is the only way to the account, to deleting it, and to the phone's own connections.
            if !flow.celebrating {
                Tile(padding: 0) { settingsRow }.padding(.top, 12)
            }
        }
        .onChange(of: flow.celebrating) { _, now in
            guard now else { return }
            World.shared.flash.velocity = 9
            World.shared.jump()
        }
    }

    private func step(_ number: Int, _ words: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text("\(number).").noctis(.label, .accent, tabular: true)
            Text(words).noctis(.label).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: How it is

    @ViewBuilder private var clock: some View {
        VStack(alignment: .leading, spacing: 8) {
            SampleBanner(inline: true).padding(.bottom, 4)
            Text(model.boardName).font(.largeTitle.weight(.bold)).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            StatusLine(onNight: true)
            if model.outOfReach {
                if let note = model.outNote {
                    Text(note).noctis(.small, .nightSecondary).fixedSize(horizontal: false, vertical: true)
                }
                StageButton(title: "Try again", busy: model.isRefreshing) {
                    retried = false
                    Task {
                        await model.refreshAndWait(force: true)
                        retried = true
                        if model.outOfReach { Haptics.warning() }
                    }
                }
                .padding(.top, 6)
                if retried && !model.isRefreshing {
                    Text("Still no answer.").noctis(.label, .night)
                }
                wifiSteps
            }
        }
        .animation(Pace.page, value: model.outOfReach)
        .onChange(of: model.outOfReach) { _, out in if !out { retried = false; wifiHelp = false } }
        AlarmsSection()
        VStack(alignment: .leading, spacing: 14) {
            // A waiting alarm change is said with the alarms, above.
            if model.hasPendingChanges && !model.alarmsWaiting { PendingNote().transition(.opacity) }
            rows
        }
        .animation(Pace.state, value: model.hasPendingChanges)
        controls
        PillButton(title: "Unlink NOCTIS", kind: .destructive, busy: model.isUnlinking) { unlink = true }
    }

    private var wifiSteps: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                Haptics.selection()
                withAnimation(Pace.state) { wifiHelp.toggle() }
            } label: {
                Text("Still not connecting? Wi-Fi help")
                    .noctis(.label, .accent)
                    .frame(minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle(scale: 0.98, haptic: false))
            .accessibilityValue(wifiHelp ? "Expanded" : "Collapsed")
            if wifiHelp {
                step(1, "Check NOCTIS is plugged in and its screen is on.")
                step(2, "On the clock, swipe down on its face and tap Wi-Fi. Choose a 2.4 GHz network.")
                step(3, "Check this phone is online, then tap Try again.")
            }
        }
    }

    // MARK: Volume and screen

    /// Only what this clock reports, and only while it answers: a slider never stands in for a value nobody knows.
    @ViewBuilder private var controls: some View {
        let volume = model.remote?.speakerVolume
        let brightness = model.remote?.brightness
        if !model.outOfReach && model.reach != .checking && (volume != nil || brightness != nil) {
            LabeledSection("Volume and screen") {
                Tile {
                    VStack(alignment: .leading, spacing: 18) {
                        if let volume {
                            level("Volume", symbol: "speaker.wave.2.fill", value: volume, range: 0...100,
                                  draft: $volumeDraft, control: .volume)
                        }
                        if let brightness {
                            level("Screen brightness", symbol: "sun.max.fill", value: brightness, range: 5...100,
                                  draft: $brightnessDraft, control: .brightness)
                        }
                    }
                }
            }
        }
    }

    private func level(_ title: String, symbol: String, value: Int, range: ClosedRange<Double>,
                       draft: Binding<Double?>, control: AppModel.ClockControl) -> some View {
        let shown = draft.wrappedValue ?? Double(value)
        func send(_ to: Double) {
            let wanted = Int(min(range.upperBound, max(range.lowerBound, to)).rounded())
            draft.wrappedValue = Double(wanted)
            Task {
                await model.setClockControl(control, to: wanted)
                draft.wrappedValue = nil
            }
        }
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 10) {
                Image(systemName: symbol).foregroundStyle(Ink.accent).accessibilityHidden(true)
                Text(title).noctis(.label)
                Spacer(minLength: 8)
                Text("\(Int(shown.rounded()))%").noctis(.label, .secondary, tabular: true)
            }
            .accessibilityHidden(true)
            Slider(value: Binding(get: { shown }, set: { draft.wrappedValue = $0 }), in: range, onEditingChanged: { editing in
                if !editing, let to = draft.wrappedValue { Haptics.selection(); send(to) }
            })
            .tint(Ink.accent)
            .frame(minHeight: 44)
            .disabled(model.changingControl || model.isSavingAlarms || model.isUpdating)
            .accessibilityLabel(title)
            .accessibilityValue("\(Int(shown.rounded())) percent")
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: send(shown + 10)
                case .decrement: send(shown - 10)
                @unknown default: break
                }
            }
        }
    }

    // MARK: Everything about it, one tap away

    private var rows: some View {
        Tile(padding: 0) {
            VStack(spacing: 0) {
                NavigationLink(value: MainTab.assistant) {
                    SettingsRow(symbol: "waveform", title: "How it talks", detail: model.talkingSummary) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                NavigationLink(value: MainTab.connections) {
                    SettingsRow(symbol: "calendar", title: "Calendar and email", detail: model.connectionSummary) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                Button { software = true } label: {
                    SettingsRow(symbol: "arrow.down.circle", title: "Software updates", detail: model.softwareSummary,
                                lit: model.firmware?.updateReady == true) { Chevron() }
                }
                .buttonStyle(RowPressStyle())
                RowDivider()
                settingsRow
            }
        }
    }

    private var settingsRow: some View {
        Button(action: actions.profile) {
            SettingsRow(symbol: "gearshape", title: "Settings", detail: "Account, privacy and help") { Chevron() }
        }
        .buttonStyle(RowPressStyle())
    }
}
