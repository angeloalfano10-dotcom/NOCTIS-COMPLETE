import SwiftUI
import NoctisCore

/// NOCTIS itself: tap it and its eyes hop. Now, Alarms and Software lead the controls; Unlink comes last.
struct DeviceTab: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(SleepSession.self) private var sleep
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.activePage) private var active
    /// The pages opened inside this tab: how it talks, and calendar and email.
    @Binding var path: [MainTab]

    @State private var flow = LinkFlow()
    @State private var confirmUnlink = false
    @State private var showSharing = false
    @State private var promisesOpen = false
    @FocusState private var codeFocus: Bool

    /// Asking for the code (or just done with it), rather than showing how NOCTIS is.
    private var isLinking: Bool { !model.linked || flow.celebrating }

    var body: some View {
        // NOCTIS's own clock across the sky, NOCTIS looking at you, and one card: how it is, or the code to link it.
        NavigationStack(path: $path) {
        StagePage(
            numerals: { Numerals.time($0) },
            caption: { _ in captionLine },
            numeralsLabel: { "It is \($0.formatted(date: .omitted, time: .shortened)) on NOCTIS" },
            mood: stageMood,
            active: active,
            embedded: true
        ) {
            panel
        } details: {
            if isLinking {
                yours
            } else {
                linkedContent
            }
        }
        .navigationDestination(for: MainTab.self) { page in
            switch page {
            case .assistant: AssistantTab(pushed: true).clearsTabBar()
            default: ConnectionsTab(pushed: true).clearsTabBar()
            }
        }
        }
        .sheet(isPresented: $showSharing) { ShareConsentSheet(mode: .review) }
        .onChange(of: model.linked) { _, now in if now { NoctisScene.shared.hop() } }
        .confirmationDialog("Unlink NOCTIS?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Unlink", role: .destructive) { Task { await model.unlink() } }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This phone stops changing NOCTIS’s settings. NOCTIS keeps working and keeps what you told it. To have it forget that too, turn off sharing under Privacy. You can link again with a new code.")
        }
    }

    // MARK: The card

    private var captionLine: String {
        // The card below says NOCTIS isn't linked; the line over the clock is the date.
        guard model.linked else { return Date().formatted(.dateTime.weekday(.wide).month(.wide).day()) }
        switch model.reach {
        case .offline: return "NOCTIS can’t be reached"
        default: return model.boardName == "NOCTIS" ? "On NOCTIS now" : "On \(model.boardName) now"
        }
    }

    private var stageMood: StageMood {
        if isLinking { return flow.celebrating ? .happy : .look(x: 0, y: -0.5) }
        if model.reach == .offline { return .sad }
        if model.eyesAsleep { return .sleepy }
        return .open
    }

    @ViewBuilder private var panel: some View {
        if isLinking {
            StagePanel(flow.celebrating ? "Linked." : "Link NOCTIS.", soft: flow.celebrating ? "Say hello." : "Enter the code on its screen.") {
                VStack(alignment: .leading, spacing: 14) {
                    if let note = model.reachNote, !flow.celebrating { Notice(text: note, kind: .info) }
                    LinkPanel(flow: flow, focus: $codeFocus, showsHeading: false) {}
                    LinkButton(flow: flow)
                }
                .padding(.top, 4)
            }
        } else {
            StagePanel(model.reach == .offline ? "NOCTIS is offline." : "NOCTIS is online.", soft: softwareLine) {
                if let next = sleep.nextAlarm {
                    PanelRow(label: "Next alarm", value: "\(StageWords.day(of: next.at, from: adjustNow(Date()))) \(next.at.formatted(date: .omitted, time: .shortened))")
                }
                PanelRow(label: "Assistant", value: assistantLine)
                StatusLine(onNight: true)
                    .padding(.vertical, 8)
                NavigationLink(value: MainTab.assistant) {
                    Text("How NOCTIS talks")
                        .font(.system(.body, weight: .semibold))
                        .foregroundStyle(Brand.ink)
                        .frame(maxWidth: .infinity, minHeight: 52)
                        .background(Brand.cream, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(PressStyle(scale: 0.97))
            }
        }
    }

    private var softwareLine: String? {
        guard let fw = model.firmware else { return nil }
        if fw.updateReady { return "New software is ready." }
        if fw.working { return "Updating its software." }
        return "Software is up to date."
    }

    // MARK: Linked

    /// Important owner controls are near the top, below the clock’s status.
    @ViewBuilder private var linkedContent: some View {
        LabeledSection("Now", detail: "How NOCTIS is right now.") {
            VStack(spacing: 12) {
                Tile(padding: 0) {
                    VStack(spacing: 0) {
                        RowItem(glyph: .voice, title: "Assistant", detail: assistantLine)
                        divider
                        RowItem(glyph: .link, title: "Linked to this phone",
                                detail: model.link.map { $0.linkedAt.formatted(date: .abbreviated, time: .omitted) } ?? "")
                    }
                }
                if model.reach == .offline {
                    Notice(text: Say.noAnswer, kind: .info)
                }
                if model.hasPendingChanges { PendingNote() }
                SmallPill(title: "Check again", busy: model.reach == .checking && model.isRefreshing) { model.refresh(force: true) }
                    .frame(maxWidth: .infinity)
            }
        }

        AlarmsSection()
        software

        LabeledSection("Calendar and email", detail: "What’s first tomorrow, and notes NOCTIS sends for you.") {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    if nothingConnected {
                        RowItem(glyph: .calendar, title: "No calendar yet", detail: "Connect it to see what’s first.")
                        divider
                    } else {
                        RowItem(glyph: .calendar, title: "Google Calendar", detail: connLine(model.remote?.calendar))
                        divider
                        RowItem(glyph: .mail, title: "Gmail", detail: connLine(model.remote?.gmail))
                        divider
                    }
                    NavigationLink(value: MainTab.connections) {
                        RowItem(glyph: .link, title: nothingConnected ? "Connect" : "Calendar, email and weather",
                                detail: connectionsLine) { Chevron() }
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
        }

        voice

        LabeledSection("Privacy", detail: "What NOCTIS keeps, who receives it, and how to stop it.") {
            VStack(spacing: 12) {
                Tile(padding: 0) {
                    VStack(spacing: 0) {
                        PrivacyNoticeRow()
                        divider
                        Button { showSharing = true } label: {
                            RowItem(glyph: .lock, title: "Sharing", detail: model.sharingAllowed ? "On" : "Off") { Chevron() }
                        }
                        .buttonStyle(RowPressStyle())
                    }
                }
                Tile(padding: 0) {
                    DropdownRow(glyph: .shield, title: "What NOCTIS promises", open: $promisesOpen) {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(Self.promises.enumerated()), id: \.offset) { _, promise in
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(promise.title).noctis(.label)
                                    Text(promise.detail).noctis(.small, .secondary).fixedSize(horizontal: false, vertical: true)
                                }
                                .accessibilityElement(children: .combine)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, Metric.rowPadding)
                    }
                }
            }
        }

        LabeledSection("About", detail: "Things you do on NOCTIS itself.") {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    RowItem(glyph: .sun, title: "Screen glow", detail: "Its screen can brighten slowly before an alarm. Choose how long in each alarm.")
                    divider
                    RowItem(glyph: .wifi, title: "Wi-Fi", detail: "Swipe up on its face, then tap Wi-Fi. 2.4 GHz networks only.")
                }
            }
        }

        LabeledSection("Unlink", detail: "This phone stops changing NOCTIS. NOCTIS keeps working.") {
            PillButton(title: "Unlink NOCTIS", kind: .destructive, busy: model.isUnlinking) { confirmUnlink = true }
        }
        .padding(.top, 12)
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

    private var nothingConnected: Bool {
        model.remote?.calendar.linked != true && model.remote?.gmail.linked != true
    }

    // MARK: Voice, and the two pages inside this tab

    private var voice: some View {
        LabeledSection("Voice", detail: "How NOCTIS talks to you, and how to start a conversation.") {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    NavigationLink(value: MainTab.assistant) {
                        RowItem(glyph: .voice, title: "How it talks", detail: talkLine) { Chevron() }
                    }
                    .buttonStyle(RowPressStyle())
                    divider
                    RowItem(glyph: .quote, title: "Talk to it", detail: "Hold its face, then ask.")
                }
            }
        }
    }

    /// While linking: the two pages, so the owner can set NOCTIS up before the code arrives.
    private var yours: some View {
        LabeledSection("Make it yours") {
            Tile(padding: 0) {
                VStack(spacing: 0) {
                    NavigationLink(value: MainTab.assistant) {
                        RowItem(glyph: .voice, title: "How it talks", detail: talkLine) { Chevron() }
                    }
                    .buttonStyle(RowPressStyle())
                    divider
                    NavigationLink(value: MainTab.connections) {
                        RowItem(glyph: .calendar, title: "Calendar, email and weather", detail: connectionsLine) { Chevron() }
                    }
                    .buttonStyle(RowPressStyle())
                }
            }
        }
    }

    private var talkLine: String {
        let ai = model.local.ai
        return "\(ai.personality.rawValue), \(VoicePicker.gender(ai.voice).lowercased()) voice"
    }

    private var connectionsLine: String {
        var parts: [String] = []
        if model.remote?.calendar.linked == true { parts.append("Calendar") }
        if model.remote?.gmail.linked == true { parts.append("Gmail") }
        if let place = model.local.place { parts.append(place.name) }
        return parts.isEmpty ? "Nothing connected yet" : parts.joined(separator: ", ")
    }

    private var assistantLine: String {
        guard let remote = model.remote else { return "Unknown" }
        return remote.assistant ? "Ready to talk" : "Resting. It wakes when NOCTIS is online."
    }

    private func connLine(_ conn: Conn?) -> String {
        guard let conn else { return "Unknown" }
        return conn.linked ? (conn.account.isEmpty ? "Connected" : conn.account) : "Not connected"
    }

    private static let promises: [(title: String, detail: String)] = [
        ("Your phone stays quiet", "NOCTIS measures room sound during a tracked night. Only numbers leave the device for your sleep report."),
        ("Shared only when you agree", "What you set up here goes to NOCTIS’s online services after you say yes. You can take that back in your profile."),
        ("Nothing to scroll", "No feeds, no social apps and no notifications."),
        ("Estimates, labelled", "Room-sound reports show observed quiet time, bursts and missing gaps, never sleep stages or medical claims."),
        ("Not a medical device", "NOCTIS doesn’t diagnose or treat any sleep condition."),
    ]
}
