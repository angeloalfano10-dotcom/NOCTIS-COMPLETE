import SwiftUI
import NoctisCore

/// The app once it is set up: Tonight, Sleep and NOCTIS over one shared sky, the bar to move between them, the sheets that
/// open over them, and the night screen that covers everything while a night is tracked. Each page keeps its place while
/// another is shown.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.preview) private var preview
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.sunrise") private var sunrise = 10
    @AppStorage("alarm.default.tone") private var tone = 0
    @State private var tab: MainTab
    @State private var noctisPath: [MainTab]
    @State private var sheet: Sheet?
    @State private var stage = StageState()

    private enum Sheet: Identifiable {
        case profile, people, place, consent
        case alarmEditor(DeviceAlarm, isNew: Bool, conflictMessage: String?)

        var id: String {
            switch self {
            case .profile: return "profile"
            case .people: return "people"
            case .place: return "place"
            case .consent: return "consent"
            case .alarmEditor(let alarm, _, _): return "alarm-\(alarm.id)"
            }
        }
    }

    init(launch: LaunchState = .current, firstAlarm: Bool = false) {
        _tab = State(initialValue: launch.tab.tab)
        _noctisPath = State(initialValue: launch.tab.tab == launch.tab ? [] : [launch.tab])
        let initialSheet: Sheet?
        if firstAlarm {
            initialSheet = .alarmEditor(DeviceAlarm(tone: 0, sunrise: 10), isNew: true, conflictMessage: nil)
        } else if launch.showsProfile {
            initialSheet = .profile
        } else if launch.showsPeople {
            initialSheet = .people
        } else if launch.showsPlace {
            initialSheet = .place
        } else if launch.showsConsent {
            initialSheet = .consent
        } else if launch.showsAlarmConflict {
            let sampleAlarm = DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30, on: true, tone: 1, sunrise: 10, volume: 70)
            initialSheet = .alarmEditor(sampleAlarm, isNew: false, conflictMessage: "Revision conflict: alarms changed on NOCTIS (rev 4 -> rev 5).")
        } else if launch.showsAlarmEditor {
            let sampleAlarm = DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30, on: true, tone: 0, sunrise: 10, volume: 70)
            initialSheet = .alarmEditor(sampleAlarm, isNew: false, conflictMessage: nil)
        } else {
            initialSheet = nil
        }
        _sheet = State(initialValue: initialSheet)
    }

    private var actions: NoctisActions {
        NoctisActions(
            profile: { sheet = .profile },
            people: { sheet = .people },
            place: { sheet = .place },
            tab: { choose($0) },
            editAlarm: { openAlarmEditor($0) })
    }

    var body: some View {
        TabView(selection: $tab) {
            NavigationStack { TonightTab() }
                .environment(\.activePage, tab == .tonight && sleep.state == .idle)
                .tabItem { Label("Tonight", systemImage: "moon.stars.fill") }.tag(MainTab.tonight)
            SleepTab()
                .tabItem { Label("Sleep", systemImage: "bed.double.fill") }.tag(MainTab.sleep)
            DeviceTab(path: $noctisPath)
                .environment(\.activePage, tab == .device && noctisPath.isEmpty && sleep.state == .idle)
                .tabItem { Label("NOCTIS", systemImage: "deskclock.fill") }.tag(MainTab.device)
        }
        .background(Brand.night.ignoresSafeArea())
        .accessibilityHidden(sleep.state != .idle)
        .overlay { AlarmSetOverlay() }
        .overlay {
            // The night screen fades in over the page NOCTIS has just jumped off, rather than sliding up as a sheet.
            if sleep.state != .idle {
                SleepModeView().transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.45), value: sleep.state == .idle)
        .onChange(of: sleep.state == .idle) { _, idle in
            if idle { NoctisScene.shared.land() }
        }
        .environment(stage)
        .sensoryFeedback(.selection, trigger: tab)
        .tint(Ink.accent)
        .onAppear { stage.update(weather: model.current, place: model.local.place) }
        .onChange(of: model.current) { _, now in
            // A new place clears the weather for a moment: keep the sky as it is until the new weather arrives.
            if now != nil || model.local.place == nil { stage.update(weather: now, place: model.local.place) }
        }
        .onChange(of: model.local.place) { _, place in stage.update(weather: stage.fade.weather, place: place) }
        .environment(\.noctisActions, actions)
        .sheet(item: $sheet) { which in
            switch which {
            case .profile: ClockSettings().environment(stage)
            case .people: PeopleSheet(initial: model.local.contacts)
            case .place: PlaceSheet()
            case .consent: ShareConsentSheet(mode: .ask)
            case .alarmEditor(let alarm, let isNew, let conflictMessage):
                AlarmSheet(
                    alarm: alarm,
                    isNew: isNew,
                    capabilities: model.remote?.capabilities ?? AlarmCapabilities(),
                    initialConflictMessage: conflictMessage,
                    commit: { result in
                        await AlarmCoordinator.commit(result, on: model)
                    },
                    latestAlarmVersion: { id in
                        model.alarms?.first(where: { $0.id == id })
                    }
                )
            }
        }
        .task {
            // Space's pictures take a moment to draw: draw them now, in the background, so the night opens at once.
            Task.detached(priority: .utility) { SpaceArt.preload() }
        }
        .task(id: WidgetInbox.shared.pending) {
            // A tap on a widget, or the Start sleep control.
            guard !preview.isOn, let link = WidgetInbox.shared.pending else { return }
            WidgetInbox.shared.pending = nil
            await follow(link)
        }
    }

    private func openAlarmEditor(_ alarm: DeviceAlarm?) {
        guard model.alarms != nil, model.remote?.boardOffline != true, model.reach == .online else {
            choose(.device)
            return
        }
        if let alarm {
            sheet = .alarmEditor(alarm, isNew: false, conflictMessage: nil)
        } else {
            let fresh = preview.isOn ? DeviceAlarm(tone: 0, sunrise: 10)
                : DeviceAlarm(window: window, tone: tone, sunrise: sunrise)
            sheet = .alarmEditor(fresh, isNew: true, conflictMessage: nil)
        }
    }

    /// Where a widget sent the owner: a page, the wake time, or straight into the night.
    private func follow(_ link: WidgetLink) async {
        switch link {
        case .tonight: choose(.tonight)
        case .sleep: choose(.sleep)
        case .device: choose(.device)
        case .wakeTime:
            choose(.tonight)
            openAlarmEditor(sleep.nextAlarm?.alarm)
        case .refresh:
            choose(.tonight)
            model.refresh(force: true)
        case .startSleep:
            choose(.tonight)
            if sleep.isTracking { return }
            if model.remote?.tracking == true {
                sleep.receiveBoardNight(model.remote)
                return
            }
            await sleep.start()
            if sleep.syncError == nil { Haptics.success() } else { Haptics.warning() }
        }
    }

    private func choose(_ next: MainTab) {
        let target = next.tab
        tab = target
        if target == .device { noctisPath = next == target ? [] : [next] }
    }
}
