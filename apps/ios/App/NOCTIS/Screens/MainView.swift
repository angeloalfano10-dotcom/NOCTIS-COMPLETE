import SwiftUI
import NoctisCore

/// The app once it is set up. Tonight, Sleep and NOCTIS are three places to stand in one world; the alarm editor, every night and
/// the night itself are others. Going somewhere moves the camera, and only the words change over it.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @Environment(\.preview) private var preview
    @AppStorage("alarm.default.window") private var window = 30
    @AppStorage("alarm.default.tone") private var tone = 0
    @State private var tab: MainTab
    @State private var noctisPath: [MainTab]
    @State private var sheet: Sheet?
    @State private var editor: Editor?
    /// An editor asked for before NOCTIS had sent its alarms: it opens when they arrive.
    @State private var waiting: Waiting?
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

    private struct Waiting {
        /// The page it was asked from. Going somewhere else drops it.
        let tab: MainTab
        let request: Request
    }

    private enum Request {
        case edit(DeviceAlarm?), new(Int, Int), next
    }

    init(launch: LaunchState = .current) {
        _tab = State(initialValue: launch.tab.tab)
        _noctisPath = State(initialValue: launch.tab.tab == launch.tab ? [] : [launch.tab])
        _sheet = State(initialValue: launch.showsProfile ? .profile : launch.showsPeople ? .people
            : launch.showsPlace ? .place : launch.showsConsent ? .consent : nil)
        if launch.showsAlarmConflict || launch.showsAlarmEditor {
            let sample = DeviceAlarm(id: "a1", hour: 6, minute: 45, days: [1, 2, 3, 4, 5], window: 30, on: true,
                                     tone: launch.showsAlarmConflict ? 1 : 0, volume: 70)
            _editor = State(initialValue: Editor(alarm: sample, isNew: false, conflict: launch.showsAlarmConflict
                ? Say.alarmsMoved : nil))
        }
    }

    private var actions: NoctisActions {
        NoctisActions(
            profile: { sheet = .profile },
            people: { sheet = .people },
            place: { sheet = .place },
            tab: { choose($0) },
            editAlarm: { openAlarmEditor(.edit($0)) },
            newAlarm: { hour, minute in openAlarmEditor(.new(hour, minute)) })
    }

    /// Something has the whole scene: the pages' words step back and the bar goes away.
    private var covered: Bool { editor != nil || desk.showsNights || sleep.showsScreen }

    /// Where the camera stands.
    private var place: World.Place {
        if case .morning = sleep.state { return .morning }
        if sleep.showsScreen { return .night }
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
                    allAlarms: { model.alarms ?? [] },
                    close: { self.editor = nil })
                .id(editor.id)
                .transition(.opacity)
                .zIndex(1)
            }
            if desk.showsNights { AllNights().transition(.opacity).zIndex(2) }
            if sleep.showsScreen { SleepModeView().transition(.opacity).zIndex(3) }
        }
        .animation(reduceMotion ? Pace.state : Pace.page, value: covered)
        // The night screen can be closed with the night still running: the pages here have the way back to it.
        .onAppear { sleep.closable = true }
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
        .onChange(of: model.reach, initial: true) { _, _ in tellTime() }
        .onChange(of: alarmGate) { _, _ in openWaiting() }
        .onChange(of: model.linked && model.outOfReach, initial: true) { _, out in World.shared.troubled = out }
        .onChange(of: sleep.isTracking, initial: true) { _, on in World.shared.tracking = on }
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

    private var alarmGate: [Bool] { [model.canEditAlarms, checked] }

    /// NOCTIS has been asked and the answer is in.
    private var checked: Bool { model.reach != .checking && !model.isRefreshing }

    /// Opens the editor over the page that asked. Without the alarms yet, it waits for them there; when they can't be had,
    /// it says why. It never moves to another page without a word.
    private func openAlarmEditor(_ request: Request) {
        waiting = nil
        if model.canEditAlarms {
            present(request)
        } else if !model.linked {
            choose(.device)                 // where NOCTIS is linked
            model.say(Say.linkFirstAlarms)
        } else if !checked {
            waiting = Waiting(tab: tab, request: request)
            model.say(Say.gettingAlarms)
        } else {
            refuse()
        }
    }

    private func openWaiting() {
        guard let waiting else { return }
        guard waiting.tab == tab, !covered, sheet == nil else {
            self.waiting = nil
            return
        }
        if model.canEditAlarms {
            self.waiting = nil
            model.dismissToast()
            present(waiting.request)
        } else if checked {
            self.waiting = nil
            refuse()
        }
    }

    private func refuse() {
        Haptics.warning()
        if let why = model.alarmsBlockedNote { model.say(why) }
    }

    private func present(_ request: Request) {
        var alarm: DeviceAlarm?
        var time: (Int, Int)?
        switch request {
        case .edit(let asked): alarm = asked
        case .new(let hour, let minute): time = (hour, minute)
        case .next: alarm = sleep.nextAlarm?.alarm
        }
        if let alarm {
            editor = Editor(alarm: alarm, isNew: false)
        } else {
            var fresh = preview.isOn ? DeviceAlarm(tone: 0)
                : DeviceAlarm(window: window, zone: model.remote?.boardZone, tone: tone)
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
            openAlarmEditor(.next)
        case .refresh:
            choose(.tonight)
            model.refresh(force: true)
        case .startSleep:
            choose(.tonight)
            if sleep.isTracking {
                sleep.showNight()
                return
            }
            guard model.linked else {
                choose(.device)             // where NOCTIS is linked
                model.say(Say.linkFirstSleep)
                return
            }
            guard model.sharingAllowed else {
                sheet = .consent
                return
            }
            if model.remote?.tracking == true {
                sleep.receiveBoardNight(model.remote, asked: true)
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
