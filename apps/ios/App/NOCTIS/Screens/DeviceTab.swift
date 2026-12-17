import SwiftUI
import NoctisCore

struct DeviceTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.activePage) private var active
    /// The pages opened inside this tab: how it talks, and calendar and email.
    @Binding var path: [MainTab]

    @State private var flow = LinkFlow()
    @Environment(\.noctisActions) private var actions
    @State private var firstAlarm = false
    @FocusState private var codeFocus: Bool

    /// Asking for the code (or just done with it), rather than showing how NOCTIS is.
    private var isLinking: Bool { !model.linked || flow.celebrating }

    var body: some View {
        NavigationStack(path: $path) {
            StagePage(title: model.boardName, mood: stageMood, active: active) {
                panel
            } details: {
                if model.linked {
                    AlarmsSection()
                    NavigationLink(value: MainTab.assistant) {
                        Label("Voice and personality", systemImage: "waveform").frame(minHeight: 44)
                    }
                    if model.hasPendingChanges { PendingNote() }
                    if model.firmware?.updateReady == true {
                        Button("Software update available", action: actions.profile).frame(minHeight: 44)
                    }
                }
            }
        .navigationDestination(for: MainTab.self) { page in
            switch page {
            case .assistant: AssistantTab(pushed: true)
            default: ConnectionsTab(pushed: true)
            }
        }
        }
        .alert("NOCTIS is linked", isPresented: $firstAlarm) {
            if model.alarms != nil && model.reach == .online && model.remote?.boardOffline != true {
                Button("Set my first alarm") { actions.editAlarm(nil) }
            }
            Button("Not now", role: .cancel) {}
        } message: {
            Text("An alarm is confirmed only after the clock sends it back.")
        }
    }

    private var connection: String {
        if model.remote?.boardOffline == true || model.reach == .offline { return "Offline" }
        return model.reach == .online ? "Connected" : "Checking connection…"
    }

    private var stageMood: StageMood {
        if isLinking { return flow.celebrating ? .happy : .look(x: 0, y: -0.5) }
        if model.reach == .offline { return .sad }
        if model.eyesAsleep { return .sleepy }
        return .open
    }

    @ViewBuilder private var panel: some View {
        if isLinking {
            StagePanel(flow.celebrating ? "Linked." : "Link NOCTIS.", soft: flow.celebrating ? "Say hello." : "Enter the code it reads aloud.") {
                VStack(alignment: .leading, spacing: 14) {
                    if let note = model.reachNote, !flow.celebrating { Notice(text: note, kind: .info) }
                    LinkPanel(flow: flow, focus: $codeFocus, showsHeading: false) { firstAlarm = true }
                    LinkButton(flow: flow)
                }
                .padding(.horizontal, 16)
            }
        } else {
            StagePanel(connection) {
                if let next = model.nextDisplayedAlarm(at: adjustNow(Date())) {
                    PanelRow(label: model.reach == .online && model.remote?.boardOffline != true ? "Next alarm" : "Last known alarm",
                             value: next.at.formatted(date: .abbreviated, time: .shortened))
                }
                if model.reach == .offline || model.remote?.boardOffline == true {
                    StageButton(title: "Reconnect", busy: model.isRefreshing) { model.refresh(force: true) }
                } else if model.alarms != nil {
                    StageButton(title: "Add alarm") { actions.editAlarm(nil) }
                        .disabled((model.alarms?.count ?? 0) >= DeviceAlarm.limit || model.reach != .online)
                }
            }
        }
    }
}

struct ClockSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctisActions) private var actions
    @State private var account = false
    @State private var people = false
    @State private var place = false
    @State private var unlink = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    NavigationLink {
                        device
                    } label: { Label("Device", systemImage: "deskclock") }
                    NavigationLink {
                        ConnectionsTab(pushed: true)
                            .environment(\.noctisActions, NoctisActions(people: { people = true }, place: { place = true },
                                tab: { destination in dismiss(); actions.tab(destination) }))
                            .sheet(isPresented: $people) { PeopleSheet(initial: model.local.contacts) }
                            .sheet(isPresented: $place) { PlaceSheet() }
                    } label: { Label("Connections", systemImage: "link") }
                    NavigationLink {
                        AssistantTab(pushed: true)
                    } label: { Label("Assistant", systemImage: "waveform") }
                }
                Section {
                    Button { account = true } label: { Label("Account & Privacy", systemImage: "hand.raised") }
                    NavigationLink {
                        support
                    } label: { Label("About & Support", systemImage: "info.circle") }
                }
            }
            .navigationTitle("Settings")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .sheet(isPresented: $account) { ProfileSheet() }
        }
    }

    private var device: some View {
        List {
            Section("Pairing") {
                if model.linked {
                    LabeledContent("Linked clock", value: model.boardName)
                    NavigationLink("Software updates") {
                        TabPage(title: "Software updates", pushed: true) { software }
                    }
                } else {
                    Button("Link my NOCTIS") { dismiss(); actions.tab(.device) }
                }
                DisclosureGroup("Wi-Fi help") {
                    Text("Swipe up on the clock face and tap Wi-Fi. Choose a 2.4 GHz network.")
                }
            }
            Section("Alarm defaults") {
                Text("New alarms start at 7:00 on weekdays with Chimes and a 10-minute sunrise. Adjust the wake window, sound and screen in each alarm.")
            }
            if model.linked {
                Section {
                    Button("Unlink NOCTIS", role: .destructive) { unlink = true }.disabled(model.isUnlinking)
                }
            }
        }
        .navigationTitle("Device")
        .confirmationDialog("Unlink NOCTIS?", isPresented: $unlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await model.unlink() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text("Your clock keeps its settings and alarms. You’ll need a new code to link again.") }
    }

    private var support: some View {
        List {
            Section("offhours") {
                LabeledContent("Version", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—")
                SwiftUI.Link("Contact support", destination: Legal.contact)
                SwiftUI.Link("Privacy policy", destination: Legal.privacy)
            }
            Section("Diagnostics") {
                LabeledContent("Software", value: model.firmware?.version ?? "Unknown")
                if let date = model.alarmsConfirmedAt { LabeledContent("Last alarm check", value: date.formatted()) }
                if let rev = model.remote?.revision { LabeledContent("Alarm revision", value: String(describing: rev)) }
                if let note = model.reachNote { Text(note) }
                if model.linked { Button("Check connection") { model.refresh(force: true) } }
            }
        }
        .navigationTitle("About & Support")
    }

    private var divider: some View { Hairline().padding(.leading, Metric.rowInset) }

    // MARK: Software

    @ViewBuilder private var software: some View {
        LabeledSection("Software", detail: "NOCTIS downloads updates over Wi-Fi. You don’t need to keep this app open.") {
            VStack(spacing: 12) {
                if let fw = model.firmware {
                    Tile(padding: 0) {
                        VStack(spacing: 0) {
                            RowItem(glyph: .refresh,
                                    title: fw.phase == .trial ? "Checking new software" : "Version \(fw.version)",
                                    detail: fw.statusText)
                                .accessibilityIdentifier("softwareStatus")
                            if fw.phase == .installing, let progress = fw.percent {
                                ProgressView(value: Double(progress), total: 100)
                                    .tint(Ink.accent)
                                    .padding(.horizontal, Metric.rowPadding)
                                    .padding(.bottom, 12)
                                    .accessibilityLabel("Software install progress")
                                    .accessibilityValue("\(progress) percent")
                            }
                            if !fw.needsCable && fw.phase != .unknown {
                                divider
                                Toggle("Automatic updates", isOn: Binding(get: { fw.automatic },
                                                                          set: { on in Task { await model.setAutomaticUpdates(on) } }))
                                    .tint(Ink.accent)
                                    .padding(.vertical, 10)
                                    .padding(.horizontal, Metric.rowPadding)
                                    .disabled(!model.canReachFirmware || model.isUpdating || fw.working)
                                    .accessibilityIdentifier("automaticSoftwareUpdates")
                            }
                        }
                    }

                    if !model.canReachFirmware {
                        Notice(text: "Showing the last reported status. Refresh when NOCTIS is reachable.")
                    } else if fw.working || fw.phase == .queued {
                        Notice(text: "You can close the app. Keep NOCTIS plugged in.")
                    }

                    if let latest = fw.latest, fw.updateReady {
                        if !fw.notes.isEmpty { Notice(text: fw.notes) }
                        if let why = fw.blockedBecause {
                            Notice(text: fw.canQueue ? "The clock will wait: \(why)" : "Not now: \(why)")
                        }
                        PillButton(title: fw.canQueue ? "Update when safe" : "Install \(latest)", busy: model.isUpdating) {
                            Task { await model.installUpdate(version: latest) }
                        }
                        .disabled(!model.canReachFirmware || model.isUpdating || !fw.canInstall)
                        .accessibilityIdentifier("installSoftwareUpdate")
                        .accessibilityHint("Requests version \(latest). NOCTIS checks for a safe time.")
                    }

                    if let target = fw.cancellableVersion {
                        SmallPill(title: "Cancel queued update", busy: model.isUpdating) {
                            Task { await model.cancelUpdate(version: target) }
                        }
                        .disabled(!model.canReachFirmware || model.isUpdating)
                        .accessibilityIdentifier("cancelSoftwareUpdate")
                    }

                    if let note = model.updateNote { Notice(text: note) }

                    if !fw.following && !fw.needsCable && fw.phase != .unknown && model.canReachFirmware {
                        SmallPill(title: "Check for updates", busy: model.isUpdating) {
                            Task { await model.checkForUpdate() }
                        }
                        .disabled(model.isUpdating)
                        .accessibilityIdentifier("checkSoftwareUpdate")
                    } else {
                        softwareRefresh
                    }
                } else {
                    Notice(text: model.reach == .online && model.remote?.boardOffline != true
                           ? Say.updatesNotYet : "Connect NOCTIS to Wi-Fi to see its software.")
                    if let note = model.updateNote { Notice(text: note) }
                    softwareRefresh
                }
            }
            .task(id: [model.firmware?.phase.rawValue ?? "", scenePhase == .active ? "active" : "inactive"]) {
                guard scenePhase == .active, model.firmware?.following == true else { return }
                await model.refreshSoftwareStatus(reportError: false)
                await model.followSoftware()
            }
        }
    }

    private var softwareRefresh: some View {
        SmallPill(title: "Refresh software status", busy: false) {
            Task { await model.refreshSoftwareStatus() }
        }
        .disabled(model.isUpdating)
        .accessibilityIdentifier("refreshSoftwareStatus")
    }

}
