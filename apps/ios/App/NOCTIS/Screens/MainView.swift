import SwiftUI
import NoctisCore

/// The app once it is set up: Tonight, Sleep and NOCTIS over one shared sky, the bar to move between them, the sheets that
/// open over them, and the night screen that covers everything while a night is tracked. Each page keeps its place while
/// another is shown.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @State private var tab: MainTab
    /// Where the tab bar starts on the screen: pages keep their last lines clear of it.
    @State private var barTop: CGFloat = 0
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

    init(launch: LaunchState = .current) {
        _tab = State(initialValue: launch.tab.tab)
        _noctisPath = State(initialValue: launch.tab.tab == launch.tab ? [] : [launch.tab])
        let initialSheet: Sheet?
        if launch.showsProfile {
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
        ZStack {
            page(.tonight) { TonightTab() }
            page(.sleep) { SleepTab() }
            page(.device) { DeviceTab(path: $noctisPath) }
        }
        .environment(\.tabBarTop, barTop)
        .overlay(alignment: .bottom) {
            // The mockup's bar: its foot 26 points above the bottom of the screen (8 points into the home indicator's
            // space on a phone with one), in the colours of the page on screen.
            GeometryReader { geo in
                BrandTabBar(selection: $tab)
                    .environment(\.stageInk, stage.ink)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                    // Measured before the offset: the bar's foot at the safe area's bottom, then moved down by the offset.
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { foot in
                        barTop = foot + geo.safeAreaInsets.bottom - 26 - 62
                    }
                    .offset(y: geo.safeAreaInsets.bottom - 26)
            }
        }
        .background(Brand.night.ignoresSafeArea())
        .environment(stage)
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
            case .profile: ProfileSheet()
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
        .task(id: WidgetInbox.shared.pending) {
            // A tap on a widget, or the Start sleep control.
            guard let link = WidgetInbox.shared.pending else { return }
            WidgetInbox.shared.pending = nil
            await follow(link)
        }
        .fullScreenCover(isPresented: nightShowing) {
            SleepModeView()
                .environment(\.noctisActions, actions)
        }
    }

    /// One page: on screen and drawing NOCTIS when it is the tab chosen, kept (with its scroll and its open pages) when not.
    private func page<Content: View>(_ which: MainTab, @ViewBuilder content: () -> Content) -> some View {
        let on = tab == which
        return content()
            .environment(\.activePage, on)
            .opacity(on ? 1 : 0)
            .allowsHitTesting(on)
            .accessibilityHidden(!on)
            .zIndex(on ? 1 : 0)
            .animation(.easeInOut(duration: 0.28), value: on)
    }

    private var nightShowing: Binding<Bool> {
        Binding(get: { sleep.state != .idle }, set: { showing in if !showing { sleep.closeMorning() } })
    }

    private func openAlarmEditor(_ alarm: DeviceAlarm?) {
        guard model.alarms != nil else {
            choose(.device)
            return
        }
        if let alarm {
            sheet = .alarmEditor(alarm, isNew: false, conflictMessage: nil)
        } else {
            var fresh = DeviceAlarm()
            fresh.tone = 0
            fresh.sunrise = 10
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
        if target != tab { withAnimation(Pace.page) { tab = target } }
        if target == .device { noctisPath = next == target ? [] : [next] }
    }
}
