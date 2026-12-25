import SwiftUI
import NoctisCore

/// Settings: NOCTIS at the top, then a short list. Every row says what is chosen now, and opens its page with the system's
/// own navigation.
struct ClockSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctisActions) private var actions
    @Environment(\.preview) private var preview
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.tone") private var tone = 0
    @State private var people = false
    @State private var place = false
    @State private var wifiHelp = false
    @State private var reminder = BedtimeReminder.shared
    /// The bedtime of the reminder that was on when the page opened, so its row stays to be turned on again.
    @State private var bedtime: Int?

    var body: some View {
        NavigationStack {
            TabPage(title: "Settings", pushed: true) {
                clock.arrives(0)
                LabeledSection("NOCTIS") { Tile(padding: 0) { clockRows } }.arrives(1)
                LabeledSection("You and this app") { Tile(padding: 0) { appRows } }.arrives(2)
                MadeByOffhours()
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        Haptics.tap()
                        dismiss()
                    }
                }
            }
        }
        .tint(Ink.accent)
        .presentationDragIndicator(.visible)
        .toasts()
        .onAppear { if showsReminder { bedtime = reminder.minute } }
    }

    // MARK: The clock

    private var clock: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 18) {
                DeviceView(mood: model.eyesAsleep ? .sleep : .rest).frame(width: 92)
                VStack(alignment: .leading, spacing: 6) {
                    Text(model.linked ? model.boardName : "No clock linked")
                        .noctis(.title)
                        .fixedSize(horizontal: false, vertical: true)
                    StatusLine()
                }
                Spacer(minLength: 0)
            }
            if !model.linked {
                PillButton(title: "Link my NOCTIS", kind: .secondary, icon: .glyph(.link)) {
                    dismiss()
                    actions.tab(.device)
                }
            }
        }
    }

    // MARK: Rows

    private var clockRows: some View {
        VStack(spacing: 0) {
            row("waveform", "Voice and personality", model.talkingSummary) { AssistantTab(pushed: true) }
            RowDivider()
            row("calendar", "Calendar, email and weather", model.connectionSummary) { connections }
            RowDivider()
            if model.linked {
                row("arrow.down.circle", "Software updates", model.softwareSummary, lit: model.firmware?.updateReady == true) {
                    SoftwarePage()
                }
                RowDivider()
            }
            if !preview.isOn {
                row("alarm", "New alarms", newAlarmLine) { AlarmDefaultsPage() }
                RowDivider()
            }
            DropdownRow(glyph: .wifi, title: "Wi-Fi help", open: $wifiHelp) {
                Text("Swipe down on the clock face and tap Wi-Fi. Choose a 2.4 GHz network.")
                    .noctis(.small, .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.leading, Metric.rowInset)
                    .padding(.trailing, Metric.rowPadding)
            }
        }
    }

    private var appRows: some View {
        VStack(spacing: 0) {
            if let bedtime {
                reminderRow(bedtime)
                RowDivider()
            }
            row("hand.raised", "Account & Privacy", accountLine) { ProfileSheet() }
            RowDivider()
            row("questionmark.circle", "About & Support", "Contact us, versions, diagnostics") { SupportPage() }
        }
    }

    /// Whether a reminder is on. In the preview only a pretended one counts: the owner's real one is not part of it.
    private var showsReminder: Bool {
        reminder.on && !(preview.isOn && UserDefaults.standard.object(forKey: "noctis.bedtimeReminder.minute") != nil)
    }

    private var reminderLine: String {
        if reminder.on, let minute = reminder.minute { return "Every evening at \(AlarmFace.clock(minutes: minute - BedtimeReminder.lead))" }
        return reminder.allowed ? "Off" : "Off. Notifications for NOCTIS are off in the phone’s Settings."
    }

    /// The one notification the app sends, and the switch for it.
    private func reminderRow(_ bedtime: Int) -> some View {
        SettingsRow(symbol: "bell", title: "Bedtime reminder", detail: reminderLine) {
            Toggle("Bedtime reminder", isOn: Binding(get: { reminder.on }, set: { on in
                Haptics.selection()
                Task { await reminder.set(on, bedtime: bedtime, pretend: preview.isOn) }
            }))
            .labelsHidden()
        }
    }

    private func row<Page: View>(_ symbol: String, _ title: String, _ detail: String, lit: Bool = false,
                                 @ViewBuilder page: () -> Page) -> some View {
        NavigationLink(destination: page()) {
            SettingsRow(symbol: symbol, title: title, detail: detail, lit: lit) { Chevron() }
        }
        .buttonStyle(RowPressStyle())
    }

    /// The connections open their own sheets here, over Settings.
    private var connections: some View {
        ConnectionsTab(pushed: true)
            .environment(\.noctisActions, NoctisActions(people: { people = true }, place: { place = true },
                                                        tab: { destination in dismiss(); actions.tab(destination) }))
            .sheet(isPresented: $people) { PeopleSheet(initial: model.local.contacts) }
            .sheet(isPresented: $place) { PlaceSheet() }
    }

    private var newAlarmLine: String {
        let sound = DeviceAlarm.tones.indices.contains(tone) ? DeviceAlarm.tones[tone] : DeviceAlarm.tones[0]
        return sound + (window == 0 ? ", at the exact time" : ", up to \(window) min early")
    }

    private var accountLine: String {
        if preview.isOn { return "Preview" }
        guard let person = model.person else { return "Without an account" }
        return person.name.isEmpty ? person.email : person.name
    }
}

// MARK: - What a new alarm starts with

struct AlarmDefaultsPage: View {
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.tone") private var tone = 0

    private var windowIndex: Binding<Int> {
        Binding(get: { DeviceAlarm.windows.firstIndex(of: window) ?? 0 },
                set: { window = DeviceAlarm.windows[$0] })
    }

    var body: some View {
        TabPage(title: "New alarms", pushed: true) {
            PageIntro("What a new alarm starts with. You can change it for each one.").arrives(0)
            LabeledSection("Wake window") {
                VStack(alignment: .leading, spacing: 10) {
                    Segmented(items: DeviceAlarm.windows.map { $0 == 0 ? "Off" : "\($0) min" }, selection: windowIndex,
                              title: "Wake window")
                    Footnote(window == 0
                             ? "NOCTIS rings at the exact alarm time."
                             : "During a tracked night, NOCTIS may ring up to \(window) minutes early based on room sound.")
                        .contentTransition(.opacity)
                        .animation(Pace.state, value: window)
                }
            }
            .arrives(1)
            LabeledSection("Sound") { Tile(padding: 0) { sounds } }.arrives(2)
        }
    }

    private var sounds: some View {
        VStack(spacing: 0) {
            ForEach(DeviceAlarm.tones.indices, id: \.self) { i in
                if i > 0 { Hairline().padding(.leading, Metric.rowPadding) }
                sound(i)
            }
        }
        .animation(Pace.state, value: tone)
    }

    private func sound(_ i: Int) -> some View {
        let on = i == tone
        return Button {
            guard !on else { return }
            Haptics.selection()
            tone = i
        } label: {
            RowItem(title: DeviceAlarm.tones[i], tone: on ? .accent : .primary) {
                if on { TickMark().transition(.opacity) }
            }
        }
        .buttonStyle(PressStyle(scale: 0.985, haptic: false))
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

// MARK: - About & Support

struct SupportPage: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL

    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "—"
    }

    var body: some View {
        TabPage(title: "About & Support", pushed: true) {
            LabeledSection("offhours") { Tile(padding: 0) { offhours } }.arrives(0)
            LabeledSection("Diagnostics") {
                VStack(alignment: .leading, spacing: 12) {
                    Tile(padding: 0) { facts }
                    if let note = model.outNote ?? model.reachNote { Notice(text: note) }
                    if model.linked {
                        SmallPill(title: "Check connection", busy: model.isRefreshing) { model.refresh(force: true) }
                    }
                }
            }
            .arrives(1)
        }
    }

    private var offhours: some View {
        VStack(spacing: 0) {
            Button { openURL(Legal.contact) } label: {
                RowItem(glyph: .mail, title: "Contact support", detail: "hello@offhours.tech") { Chevron() }
            }
            .buttonStyle(RowPressStyle())
            RowDivider()
            Button { openURL(Legal.privacy) } label: {
                RowItem(glyph: .shield, title: "Privacy policy", detail: "offhours.tech/privacy") { Chevron() }
            }
            .buttonStyle(RowPressStyle())
        }
    }

    private var facts: some View {
        VStack(spacing: 0) {
            FactRow(title: "App version", value: version)
            line
            FactRow(title: "NOCTIS software", value: model.firmware?.version ?? "Unknown")
            if let date = model.alarmsConfirmedAt {
                line
                FactRow(title: "Last alarm check", value: date.formatted())
            }
            if let revision = model.remote?.revision {
                line
                FactRow(title: "Alarm revision", value: String(revision))
            }
        }
    }

    private var line: some View { Hairline().padding(.leading, Metric.rowPadding) }
}
