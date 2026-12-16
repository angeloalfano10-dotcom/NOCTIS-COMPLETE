import GoogleSignIn
import NoctisCore
import SwiftUI

@main
struct NoctisApp: App {
    @State private var model: AppModel
    /// The nights this phone tracks, and the one being tracked.
    @State private var sleep: SleepSession
    /// The sample app, while someone is looking around. The real one waits underneath, untouched.
    @State private var sample: AppModel?
    @State private var sampleSleep: SleepSession?
    private let connectivity = Connectivity()

    init() {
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
            await real.refreshAndWait(force: true)
            let result = await real.startSleepFromShortcut()
            SharedSnapshotStore.save(real.nextAlarmSnapshot())
            return result
        }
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
                .onOpenURL { url in GIDSignIn.sharedInstance.handle(url) }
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
