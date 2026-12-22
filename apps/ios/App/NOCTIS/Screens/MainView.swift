import SwiftUI
import NoctisCore

/// The app once it is set up. Tonight, Sleep and NOCTIS are three places to stand in one world; the alarm editor, every night and
/// the night itself are others. Going somewhere moves the camera, and only the words change over it.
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
    @State private var editor: Editor?
    @State private var stage = StageState()
    @State private var desk = SleepDesk.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.scenePhase) private var phase

    private enum Sheet: String, Identifiable {
        case profile, people, place, consent
        var id: String { rawValue }
    }

    /// The alarm being set, over the page it was opened from.
    private struct Editor: Identifiable, Equatable {
        let id = UUID()
        let alarm: DeviceAlarm
        let isNew: Bool
        var conflict: String?
    }

    init(launch: LaunchState = .current) {
        _tab = State(initialValue: launch.tab.tab)
        _noctisPath = State(initialValue: launch.tab.tab == launch.tab ? [] : [launch.tab])
        _sheet = State(initialValue: launch.showsProfile ? .profile : launch.showsPeople ? .people
            : launch.showsPlace ? .place : launch.showsConsent ? .consent : nil)
        if launch.showsAlarmConflict || launch.showsAlarmEditor {
            let sample = DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30, on: true,
                                     tone: launch.showsAlarmConflict ? 1 : 0, sunrise: 10, volume: 70)
            _editor = State(initialValue: Editor(alarm: sample, isNew: false, conflict: launch.showsAlarmConflict
                ? "Revision conflict: alarms changed on NOCTIS (rev 4 -> rev 5)." : nil))
        }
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

    /// Something has the whole scene: the pages' words step back and the bar goes away.
    private var covered: Bool { editor != nil || desk.showsNights || sleep.state != .idle }

    /// Where the camera stands.
    private var place: World.Place {
        if case .morning = sleep.state { return .morning }
        if sleep.state != .idle { return .night }
        if editor != nil { return .alarm }
        if desk.showsNights { return .nights }
        switch tab {
        case .sleep: return .sleep
        case .device: return model.linked ? .noctis : .link
        default: return .tonight
        }
    }

    private var tabIndex: Int { tab == .sleep ? 1 : tab == .device ? 2 : 0 }

    var body: some View {
        ZStack {
            tabs
                .environment(\.veiled, covered)
                .allowsHitTesting(!covered)
                .accessibilityHidden(covered)
            if let editor {
                AlarmSheet(
                    alarm: editor.alarm,
                    isNew: editor.isNew,
                    capabilities: model.remote?.capabilities ?? AlarmCapabilities(),
                    initialConflictMessage: editor.conflict,
                    commit: { await AlarmCoordinator.commit($0, on: model) },
                    latestAlarmVersion: { id in model.alarms?.first { $0.id == id } },
                    close: { self.editor = nil })
                .id(editor.id)
                .transition(.opacity)
                .zIndex(1)
            }
            if desk.showsNights { AllNights().transition(.opacity).zIndex(2) }
            if sleep.state != .idle { SleepModeView().transition(.opacity).zIndex(3) }
        }
        .animation(reduceMotion ? Pace.state : Pace.page, value: covered)
        .background(Brand.night.ignoresSafeArea())
        .overlay { AlarmSetOverlay() }
        .environment(stage)
        .environment(\.noctisActions, actions)
        .onChange(of: place, initial: true) { _, next in
            tellTime()
            World.shared.arrive(next)
        }
        .onChange(of: covered) { _, now in if now { Haptics.bloom() } else { Haptics.land() } }
        .onChange(of: tab) { _, _ in Haptics.selection() }
        .onChange(of: sleep.state) { _, state in
            // The night needs the scene, and a page opened inside the NOCTIS tab would cover it.
            if state != .idle { editor = nil; desk.showsNights = false; sheet = nil; tab = .tonight }
        }
        .onChange(of: model.local.place, initial: true) { _, place in
            stage.update(place: place)
            follow()
        }
        .onChange(of: model.reach, initial: true) { _, reach in World.shared.troubled = model.linked && reach == .offline; tellTime() }
        .onChange(of: reduceMotion, initial: true) { _, now in World.shared.still = now || OnboardingScene.still }
        .onChange(of: TestLab.shared.hourShift) { _, _ in follow(); tellTime() }
        .onChange(of: sheet) { _, now in if now != nil { Haptics.bloom() } }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .profile: ClockSettings().environment(\.noctisActions, actions)
                case .people: PeopleSheet(initial: model.local.contacts)
                case .place: PlaceSheet()
                case .consent: ShareConsentSheet(mode: .ask)
                }
            }
            .environment(stage)
            .tint(Ink.accent)
        }
        .task(id: sleep.book.nights.map(\.id)) { await desk.read(sleep.book.nights) }
        .task(id: phase == .active) {
            guard phase == .active else { return }
            follow()
            while !Task.isCancelled {
                tellTime()
                try? await Task.sleep(for: .seconds(15))
            }
        }
        .task(id: WidgetInbox.shared.pending) {
            // A tap on a widget, or the Start sleep control.
            guard !preview.isOn, let link = WidgetInbox.shared.pending else { return }
            WidgetInbox.shared.pending = nil
            await follow(link)
        }
    }

    private var tabs: some View {
        TabView(selection: $tab) {
            page(.tonight, "Tonight", .tonight) { TonightTab() }
            page(.sleep, "Sleep", .sleep) { SleepTab() }
            page(.device, "NOCTIS", .noctis) { DeviceTab(path: $noctisPath) }
        }
        .tint(.white)
        .background { TabIconPlayer(open: tabIndex, still: reduceMotion || OnboardingScene.still).accessibilityHidden(true) }
    }

    private func page<Content: View>(_ which: MainTab, _ title: String, _ icon: TabIcon,
                                     @ViewBuilder content: () -> Content) -> some View {
        content()
            .tint(Ink.accent)
            .environment(\.activePage, tab == which && !covered)
            .environment(\.worldPage, tab == which)
            .toolbar(covered ? .hidden : .visible, for: .tabBar)
            .tabItem {
                Image(uiImage: TabIcon.resting(icon, open: false))
                Text(title)
            }
            .tag(which)
    }

    private var minutes: Double {
        let c = Calendar.current.dateComponents([.hour, .minute, .second], from: adjustNow(Date()))
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0)) + Double(c.second ?? 0) / 60
    }

    private func tellTime() { World.shared.set(now: minutes) }

    private func follow() {
        World.shared.follow(latitude: stage.place?.lat, longitude: stage.place?.lon,
                            midnight: Calendar.current.startOfDay(for: adjustNow(Date())))
    }

    private func openAlarmEditor(_ alarm: DeviceAlarm?, at time: (Int, Int)? = nil) {
        guard model.alarms != nil, model.remote?.boardOffline != true, model.reach == .online else {
            choose(.device)
            return
        }
        if let alarm {
            editor = Editor(alarm: alarm, isNew: false)
        } else {
            var fresh = preview.isOn ? DeviceAlarm(tone: 0, sunrise: 10)
                : DeviceAlarm(window: window, tone: tone, sunrise: sunrise)
            if let time { fresh.hour = time.0; fresh.minute = time.1 }
            editor = Editor(alarm: fresh, isNew: true)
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
