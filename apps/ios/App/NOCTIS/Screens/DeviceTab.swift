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
        WorldPage(refresh: true) { height in
            ZStack(alignment: .top) {
                NoctisTouch()
                    .frame(height: Design.y(isLinking ? 250 : 400))
                    .padding(.top, Design.y(90))
                VStack(alignment: .leading, spacing: 28) {
                    if isLinking { link } else { clock }
                }
                .padding(.horizontal, Metric.margin)
                .padding(.top, Design.y(isLinking ? 356 : 506))
                .padding(.bottom, 32)
                .animation(Pace.page, value: isLinking)
            }
            .frame(minHeight: height, alignment: .top)
            .underVeil()
        }
        .toolbar(.hidden, for: .navigationBar)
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
                      detail: flow.celebrating ? "Say hello." : "Hold its face, say “Link my phone,” then type the six digits it reads out.")
            if let note = model.reachNote, !flow.celebrating { Notice(text: note, kind: .info) }
            LinkPanel(flow: flow, focus: $codeFocus, showsHeading: false) { justLinked = true }
            LinkButton(flow: flow)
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

    // MARK: How it is

    private var out: Bool { model.reach == .offline || model.remote?.boardOffline == true }

    @ViewBuilder private var clock: some View {
        VStack(alignment: .leading, spacing: 8) {
            SampleBanner(inline: true).padding(.bottom, 4)
            Text(model.boardName).font(.largeTitle.weight(.bold)).foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            StatusLine(onNight: true)
            if out {
                if let note = model.reachNote {
                    Text(note).noctis(.small, .nightSecondary).fixedSize(horizontal: false, vertical: true)
                }
                StageButton(title: "Reconnect", busy: model.isRefreshing) { model.refresh(force: true) }
                    .padding(.top, 6)
            }
        }
        .animation(Pace.page, value: out)
        AlarmsSection()
        VStack(alignment: .leading, spacing: 14) {
            if model.hasPendingChanges { PendingNote().transition(.opacity) }
            rows
        }
        .animation(Pace.state, value: model.hasPendingChanges)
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
