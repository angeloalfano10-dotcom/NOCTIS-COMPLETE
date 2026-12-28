import GoogleSignIn
import NoctisCore
import SwiftUI
import UserNotifications

@main
struct NoctisApp: App {
    @State private var model: AppModel
    /// The nights this phone tracks, and the one being tracked.
    @State private var sleep: SleepSession
    /// The sample app, while someone is looking around. The real one waits underneath, untouched.
    @State private var sample: AppModel?
    @State private var sampleSleep: SleepSession?
    private let connectivity = Connectivity()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // Set before launch ends, so a tap on the bedtime reminder that opens the app is not lost.
        NotificationTaps.shared.register()
        // The sleep coach's sentences tell the time the way the phone does (12 or 24 hour).
        #if DEBUG
        if let scenario = Demo.scenario {
            let demo = Demo.makeModel(scenario)
            _model = State(initialValue: demo)
            _sleep = State(initialValue: Demo.makeSleep(scenario, model: demo))
            if scenario == .preview {
                let fixed = Demo.clock
                let preview = PreviewMode.makeModel(now: { fixed })
                _sample = State(initialValue: preview)
                _sampleSleep = State(initialValue: PreviewMode.makeSleep(model: preview, now: fixed))
            }
            return
        }
        #endif
        let appleEnabled = (Bundle.main.object(forInfoDictionaryKey: "NoctisSignInWithApple") as? String) == "YES"
        let real = AppModel(
            account: FirebaseAccountService(appleEnabled: appleEnabled),
            store: FileLocalStore(),
            secrets: KeychainSecretStore(),
            weather: OpenMeteo(),
            bridges: RelayBridgeProvider(),
            deviceCalendar: EventKitCalendar(),
            externalSleep: HealthSleepReader(),
            appleSignInEnabled: appleEnabled)
        _model = State(initialValue: real)
        _sleep = State(initialValue: SleepSession(book: SleepBook(store: FileSleepStore()), noctis: real))
        ShortcutRuntime.performStartSleep = { [weak real] in
            guard let real else { return .failure(.notLinked) }
            // Siri can open the app without a screen, so nothing has loaded the link yet. Starting twice does no harm.
            real.start()
            await real.refreshAndWait(force: true)
            let result = await real.startSleepFromShortcut()
            if real.linked { SharedSnapshotStore.save(real.nextAlarmSnapshot()) }
            return result
        }
        ShortcutRuntime.performEndSleep = { [weak real] in
            guard let real else { return .failure(.notLinked) }
            real.start()
            await real.refreshAndWait(force: true)
            let result = await real.endSleepFromShortcut()
            if real.linked { SharedSnapshotStore.save(real.nextAlarmSnapshot()) }
            return result
        }
        ShortcutRuntime.nextAlarm = { [weak real] in
            guard let real else { return ShortcutFailure.notLinked.message }
            return await ShortcutRuntime.answerNextAlarm(real)
        }
    }

    /// The widgets show the owner's own NOCTIS: never the sample app, nor the demo the screenshots use.
    private var widgetsLive: Bool {
        #if DEBUG
        if Demo.scenario != nil { return false }
        #endif
        return sample == nil
    }

    /// Everything the widgets show, so they are written again when any of it changes.
    private var widgetKey: String {
        var parts: [String] = []
        parts.append(model.alarmsConfirmedAt.map { String($0.timeIntervalSince1970) } ?? "-")
        for alarm in model.alarms ?? [] { parts.append("\(alarm.id)@\(alarm.hour):\(alarm.minute):\(alarm.on)") }
        parts.append(String(describing: model.linked))
        parts.append(String(describing: model.reach))
        if let weather = model.current { parts.append("\(weather.condition.rawValue) \(weather.temperature) \(weather.place)") }
        parts.append(String(describing: sleep.state))
        parts.append(sleep.book.latest?.id.uuidString ?? "-")
        parts.append(String(model.events?.count ?? -1))
        parts.append(String(sample == nil))
        return parts.joined(separator: "|")
    }

    private var preview: PreviewControl {
        PreviewControl(
            isOn: sample != nil,
            start: {
                let preview = PreviewMode.makeModel()
                sample = preview
                sampleSleep = PreviewMode.makeSleep(model: preview)
            },
            leave: {
                // Back to where they were: from the app itself the preview is only offered on the NOCTIS tab.
                LaunchState.returnTab = model.gate == .main ? .device : nil
                OnboardingScene.skipOpening = model.gate != .main
                sampleSleep?.eraseAll()
                sampleSleep = nil
                sample = nil
            })
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .id(sample == nil ? "app" : "preview")        // each starts afresh: its own screens, its own sheets
                .environment(sample ?? model)
                .environment(sampleSleep ?? sleep)
                .environment(\.preview, preview)
                .tint(Ink.accent)
                .onChange(of: model.remote?.tracking) { _, _ in
                    if widgetsLive { sleep.receiveBoardNight(model.remote) }
                }
                .onChange(of: model.alarmsConfirmedAt) { _, _ in
                    if sample == nil {
                        sleep.receiveBoardNight(model.remote)
                        SharedSnapshotStore.save(model.nextAlarmSnapshot())
                    }
                }
                .onChange(of: model.reach) { _, _ in
                    if sample == nil {
                        SharedSnapshotStore.save(model.nextAlarmSnapshot())
                    }
                }
                .onOpenURL { url in
                    if let link = WidgetLink(url: url) {
                        WidgetInbox.shared.pending = link
                    } else {
                        GIDSignIn.sharedInstance.handle(url)
                    }
                }
                .onChange(of: scenePhase) { _, phase in
                    guard widgetsLive else { return }
                    if phase == .active { WidgetInbox.shared.collectFromControl() }
                    if phase == .background { WidgetPublisher.publishBeforeSuspending(model: model, sleep: sleep) }
                }
                .task(id: scenePhase == .active && sample == nil ? model.link?.channel : nil) {
                    guard scenePhase == .active, sample == nil, model.link != nil else { return }
                    await model.watchAlarmChanges()
                }
                .task(id: widgetKey) {
                    // What the widgets show follows the app: a moment after anything they show changes.
                    guard widgetsLive else { return }
                    try? await Task.sleep(for: .seconds(2))
                    guard !Task.isCancelled else { return }
                    await WidgetPublisher.publish(model: model, sleep: sleep, pictures: true)
                }
                .task {
                    connectivity.start { [model] online in model.connectionChanged(online: online) }
                }
                .task(id: sample == nil) {
                    // The night looks at the clock now and then, so a night left running ends by itself.
                    let night = sampleSleep ?? sleep
                    while !Task.isCancelled {
                        try? await Task.sleep(for: .seconds(20))
                        night.tick()
                    }
                }
        }
    }
}

/// A tap on the bedtime reminder lands on Tonight; its Start sleep button begins the night.
private final class NotificationTaps: NSObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationTaps()
    /// The same words BedtimeReminder files its notification under.
    private static let reminder = "noctis.bedtime", start = "noctis.bedtime.start"

    func register() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let action = UNNotificationAction(identifier: Self.start, title: "Start sleep", options: [.foreground])
        center.setNotificationCategories([UNNotificationCategory(identifier: Self.reminder, actions: [action],
                                                                 intentIdentifiers: [])])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let ours = response.notification.request.identifier == Self.reminder
        let action = response.actionIdentifier
        DispatchQueue.main.async {
            if ours && action != UNNotificationDismissActionIdentifier {
                MainActor.assumeIsolated { WidgetInbox.shared.pending = action == Self.start ? .startSleep : .tonight }
            }
            completionHandler()
        }
    }
}
