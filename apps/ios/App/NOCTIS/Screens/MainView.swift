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
    @State private var sleepPath: [UUID] = []
    /// The pages opened so far: each is built the first time it is asked for, and keeps its place from then on.
    @State private var opened: Set<MainTab>
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var sheet: Sheet?
    @State private var stage = StageState()
    /// True once the night screen covers the pages: they stop drawing NOCTIS.
    @State private var nightCovers = false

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
        _opened = State(initialValue: [launch.tab.tab])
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
            editAlarm: { openAlarmEditor($0) },
            newAlarm: { hour, minute in openAlarmEditor(nil, at: (hour, minute)) })
    }

    var body: some View {
        ZStack {
            page(.tonight) {
                NavigationStack { TonightTab() }
                    .environment(\.activePage, tab == .tonight && !nightCovers)
            }
            page(.sleep) {
                SleepTab(path: $sleepPath)
                    .environment(\.activePage, tab == .sleep && !nightCovers)
            }
            page(.device) {
                DeviceTab(path: $noctisPath)
                    .environment(\.activePage, tab == .device && noctisPath.isEmpty && !nightCovers)
            }
        }
        .environment(\.barRoom, EyeBar.room)
        .overlay(alignment: .bottom) {
            EyeBar(tab: $tab)
                .padding(.bottom, 4)
                .frame(maxHeight: .infinity, alignment: .bottom)
                .ignoresSafeArea(.keyboard)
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
            if idle {
                nightCovers = false
                NoctisScene.shared.land()
            } else {
                // The page under the night screen keeps drawing NOCTIS until the night screen has fully faded in.
                Task {
                    try? await Task.sleep(for: .milliseconds(700))
                    if sleep.state != .idle { nightCovers = true }
                }
            }
        }
        .onAppear { nightCovers = sleep.state != .idle }
        .environment(stage)
        .tint(Ink.accent)
        .onAppear { stage.update(weather: TestLab.shared.weather(over: model.current), place: model.local.place) }
        .onChange(of: model.current) { _, now in
            // A new place clears the weather for a moment: keep the sky as it is until the new weather arrives.
            if now != nil || model.local.place == nil {
                stage.update(weather: TestLab.shared.weather(over: now), place: model.local.place)
            }
        }
        .onChange(of: TestLab.shared.sky) { _, _ in
            stage.update(weather: TestLab.shared.weather(over: model.current), place: model.local.place)
        }
        .onChange(of: model.local.place) { _, place in stage.update(weather: stage.fade.weather, place: place) }
        .environment(\.noctisActions, actions)
        .onChange(of: tab) { _, now in opened.insert(now) }
        .onChange(of: sheet?.id) { _, id in if id != nil { Haptics.bloom() } }
        .sheet(item: $sheet) { which in
            Group {
            switch which {
            case .profile: ClockSettings().environment(\.noctisActions, actions)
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
            .environment(stage)
            .environment(\.barRoom, 0)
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

    /// One of the pages. They lie on top of each other under one sky: the one you leave drifts off the way you came from.
    @ViewBuilder private func page<Content: View>(_ which: MainTab, @ViewBuilder content: () -> Content) -> some View {
        let order: [MainTab] = [.tonight, .sleep, .device]
        let side = CGFloat((order.firstIndex(of: which) ?? 0) - (order.firstIndex(of: tab) ?? 0))
        if opened.contains(which) || which == tab {
            content()
                .opacity(which == tab ? 1 : 0)
                .offset(x: reduceMotion ? 0 : min(max(side, -1), 1) * 44)
                .allowsHitTesting(which == tab)
                .accessibilityHidden(which != tab)
                .animation(reduceMotion ? Pace.state : Pace.page, value: tab)
                .zIndex(which == tab ? 1 : 0)
        }
    }

    private func openAlarmEditor(_ alarm: DeviceAlarm?, at time: (Int, Int)? = nil) {
        guard model.alarms != nil, model.remote?.boardOffline != true, model.reach == .online else {
            choose(.device)
            return
        }
        if let alarm {
            sheet = .alarmEditor(alarm, isNew: false, conflictMessage: nil)
        } else {
            var fresh = preview.isOn ? DeviceAlarm(tone: 0, sunrise: 10)
                : DeviceAlarm(window: window, tone: tone, sunrise: sunrise)
            if let time { fresh.hour = time.0; fresh.minute = time.1 }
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
