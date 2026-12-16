import SwiftUI
import NoctisCore

/// The app once it is set up: Tonight, Sleep and NOCTIS, the sheets that open over them, and the night screen that covers
/// everything while a night is tracked.
struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(SleepSession.self) private var sleep
    @State private var tab: MainTab
    @State private var noctisPath: [MainTab]
    @State private var sheet: Sheet?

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
        TabView(selection: $tab) {
            TonightTab()
                .tabItem { Label("Tonight", systemImage: "moon.stars") }
                .tag(MainTab.tonight)
            SleepTab()
                .tabItem { Label("Sleep", systemImage: "bed.double") }
                .tag(MainTab.sleep)
            DeviceTab(path: $noctisPath)
                .tabItem { Label { Text("NOCTIS") } icon: { Image(uiImage: GlyphImage.template(.device)) } }
                .tag(MainTab.device)
        }
        .tint(Ink.accent)
        .environment(\.noctisActions, actions)
        .onChange(of: tab) { _, _ in Haptics.selection() }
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
        .fullScreenCover(isPresented: nightShowing) {
            SleepModeView()
                .environment(\.noctisActions, actions)
        }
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

    private func choose(_ next: MainTab) {
        let target = next.tab
        if target != tab { withAnimation(Pace.page) { tab = target } }
        if target == .device { noctisPath = next == target ? [] : [next] }
    }
}
