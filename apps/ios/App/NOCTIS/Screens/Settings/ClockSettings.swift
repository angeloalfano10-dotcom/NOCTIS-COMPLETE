import SwiftUI
import UIKit
import NoctisCore

/// Settings: NOCTIS at the top, then a short list. Every row says what is chosen now, and opens its page with the system's
/// own navigation.
struct ClockSettings: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.noctisActions) private var actions
    @Environment(\.preview) private var preview
    @Environment(\.openURL) private var openURL
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.tone") private var tone = 0
    @State private var people = false
    @State private var place = false
    @State private var wifiHelp = false
    @State private var reminder = BedtimeReminder.shared
    @State private var widgetsHelp = false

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
        .task { if !preview.isOn { await reminder.refresh() } }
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
                PillButton(title: "Link NOCTIS", kind: .secondary, icon: .glyph(.link)) {
                    dismiss()
                    actions.tab(.device)
                }
            }
        }
    }

    // MARK: Rows

    /// Linked, the clock's own pages live on the NOCTIS tab. Without a clock that tab is the code, so they open from here.
    private var clockRows: some View {
        VStack(spacing: 0) {
            if !model.linked {
                row("waveform", "How it talks", model.talkingSummary) { AssistantTab(pushed: true) }
                RowDivider()
                row("calendar", "Calendar and email", model.connectionSummary) { connections }
                RowDivider()
            }
            if !preview.isOn {
                row("alarm", "New alarms", newAlarmLine) { AlarmDefaultsPage() }
                RowDivider()
            }
            DropdownRow(glyph: .wifi, title: "Wi-Fi help", open: $wifiHelp) {
                helpText("Swipe down on the clock face and tap Wi-Fi. Choose a 2.4 GHz network.")
            }
        }
    }

    private var appRows: some View {
        VStack(spacing: 0) {
            if showsReminder {
                reminderRows
                RowDivider()
            }
            DropdownRow(glyph: .device, title: "Add widgets", open: $widgetsHelp) {
                VStack(alignment: .leading, spacing: 10) {
                    helpText("Home Screen: touch and hold an empty spot, tap Edit or +, then search for NOCTIS.")
                    helpText("Lock Screen: touch and hold it, tap Customize, pick the Lock Screen, tap the widget space and choose NOCTIS.")
                }
            }
            RowDivider()
            row("hand.raised", "Account & Privacy", accountLine) { ProfileSheet() }
            RowDivider()
            row("questionmark.circle", "About & Support", "Contact us and versions") { SupportPage() }
        }
    }

    private func helpText(_ words: String) -> some View {
        Text(words)
            .noctis(.small, .secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, Metric.rowInset)
            .padding(.trailing, Metric.rowPadding)
    }

    /// In the preview only a pretended reminder counts: the owner's real one is not part of it.
    private var showsReminder: Bool {
        !(preview.isOn && UserDefaults.standard.object(forKey: "noctis.bedtimeReminder.minute") != nil)
    }

    private var bedtime: Int { reminder.minute ?? reminder.lastMinute ?? 23 * 60 }

    private var reminderLine: String {
        if reminder.on { return "Every evening at \(AlarmFace.clock(minutes: bedtime - BedtimeReminder.lead)), \(BedtimeReminder.lead) minutes before bed" }
        return reminder.allowed ? "Off" : "Off. Notifications for NOCTIS are off in the phone’s Settings."
    }

    private var bedtimeSelection: Binding<Date> {
        Binding(get: {
            Calendar.current.date(bySettingHour: bedtime / 60, minute: bedtime % 60, second: 0, of: Date()) ?? Date()
        }, set: { date in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: date)
            let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            if reminder.on {
                Task { await reminder.set(true, bedtime: minute, pretend: preview.isOn) }
            } else {
                reminder.remember(minute, pretend: preview.isOn)
            }
        })
    }

    /// The one notification the app sends: its switch and its bedtime.
    private var reminderRows: some View {
        VStack(spacing: 0) {
            SettingsRow(symbol: "bell", title: "Bedtime reminder", detail: reminderLine) {
                Toggle("Bedtime reminder", isOn: Binding(get: { reminder.on }, set: { on in
                    Haptics.selection()
                    let minute = bedtime
                    Task { await reminder.set(on, bedtime: minute, pretend: preview.isOn) }
                }))
                .labelsHidden()
            }
            DatePicker("Bedtime", selection: bedtimeSelection, displayedComponents: .hourAndMinute)
                .padding(.leading, Metric.rowInset)
                .padding(.trailing, Metric.rowPadding)
                .padding(.bottom, 10)
            if !reminder.allowed {
                SmallPill(title: "Open Settings") {
                    if let url = URL(string: UIApplication.openNotificationSettingsURLString) { openURL(url) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Metric.rowInset)
                .padding(.bottom, 12)
            }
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
            LabeledSection("How things are") {
                VStack(alignment: .leading, spacing: 12) {
                    Tile(padding: 0) { facts }
                    if let note = model.outNote ?? model.reachNote { Notice(text: note) }
                    if model.linked {
                        SmallPill(title: "Try again", busy: model.isRefreshing) { model.refresh(force: true) }
                    }
                }
            }
            .arrives(1)
        }
    }

    private var offhours: some View {
        VStack(spacing: 0) {
            Button { openURL(Legal.contact) } label: {
                RowItem(glyph: .mail, title: "Contact us", detail: "hello@offhours.tech") { Chevron() }
            }
            .buttonStyle(RowPressStyle())
            RowDivider()
            Button { openURL(Legal.privacy) } label: {
                RowItem(glyph: .shield, title: "Privacy notice", detail: "offhours.tech/privacy") { Chevron() }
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
                FactRow(title: "Alarms last checked", value: date.formatted())
            }
        }
    }

    private var line: some View { Hairline().padding(.leading, Metric.rowPadding) }
}
