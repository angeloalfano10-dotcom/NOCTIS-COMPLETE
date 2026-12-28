import AppIntents
import Foundation
import NoctisCore
import SwiftUI

/// Connects the App Intents layer to the live `AppModel` when running in-app, without importing Firebase into AppIntents.
@MainActor
enum ShortcutRuntime {
    static var performStartSleep: (@MainActor () async -> Result<String, ShortcutFailure>)?
    static var performEndSleep: (@MainActor () async -> Result<String, ShortcutFailure>)?
    static var nextAlarm: (@MainActor () async -> String)?

    /// The answer about the next alarm, after asking NOCTIS.
    static func answerNextAlarm(_ model: AppModel) async -> String {
        // Siri can open the app without a screen, so nothing has loaded the link yet. Starting twice does no harm.
        model.start()
        await model.refreshAndWait(force: true)
        let answering = model.reach == .online && model.alarms != nil && model.remote?.boardOffline != true
        return NextAlarmAnswer.words(linked: model.linked, answering: answering,
                                     next: model.nextAlarmSnapshot().nextRingAt, now: Date(),
                                     time: { $0.formatted(date: .omitted, time: .shortened) })
    }

    /// The app as Siri needs it when nothing else is running: no screens, no sign-in.
    static func coldModel() -> AppModel {
        AppModel(account: ColdLaunchAccount(), store: FileLocalStore(), secrets: KeychainSecretStore(), weather: OpenMeteo(),
                 bridges: RelayBridgeProvider())
    }
}

private enum ShortcutIntentError: Error, CustomLocalizedStringResourceConvertible {
    case message(String)

    var localizedStringResource: LocalizedStringResource {
        switch self {
        case .message(let text):
            return LocalizedStringResource(stringLiteral: text)
        }
    }
}

@MainActor
private final class ColdLaunchAccount: AccountService {
    var isConfigured: Bool { false }
    var current: Person? { nil }
    func signInWithGoogle() async throws -> Person { throw AccountError.notConfigured }
    func signInWithApple() async throws -> Person { throw AccountError.notConfigured }
    func signIn(email: String, password: String) async throws -> Person { throw AccountError.notConfigured }
    func createAccount(name: String, email: String, password: String) async throws -> Person { throw AccountError.notConfigured }
    func sendPasswordReset(email: String) async throws { throw AccountError.notConfigured }
    func sendVerification() async throws { throw AccountError.notConfigured }
    func reload() async -> Person? { nil }
    func rename(_ name: String) async throws { throw AccountError.notConfigured }
    func signOut() async {}
    func reauthenticate(_ method: ReauthMethod) async throws { throw AccountError.notConfigured }
    func deleteAccount() async throws { throw AccountError.notConfigured }
}

/// App Shortcut exposing NOCTIS's existing Start Sleep action with clear offline/refusal feedback (#16).
struct StartSleepShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Start sleep on NOCTIS"
    static var description = IntentDescription("Ask your linked bedside NOCTIS to begin tonight’s sleep session.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome: Result<String, ShortcutFailure>
        if let handler = ShortcutRuntime.performStartSleep {
            outcome = await handler()
        } else {
            let model = ShortcutRuntime.coldModel()
            model.start()
            await model.refreshAndWait(force: true)
            outcome = await model.startSleepFromShortcut()
        }

        switch outcome {
        case .success(let confirmation):
            return .result(dialog: IntentDialog(stringLiteral: confirmation))
        case .failure(let failure):
            throw ShortcutIntentError.message(failure.message)
        }
    }
}

/// App Shortcut exposing NOCTIS's End Sleep action for morning automations.
struct EndSleepShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "End sleep on NOCTIS"
    static var description = IntentDescription("End tonight’s active sleep session on your linked bedside NOCTIS.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let outcome: Result<String, ShortcutFailure>
        if let handler = ShortcutRuntime.performEndSleep {
            outcome = await handler()
        } else {
            let model = ShortcutRuntime.coldModel()
            model.start()
            await model.refreshAndWait(force: true)
            outcome = await model.endSleepFromShortcut()
        }

        switch outcome {
        case .success(let confirmation):
            return .result(dialog: IntentDialog(stringLiteral: confirmation))
        case .failure(let failure):
            throw ShortcutIntentError.message(failure.message)
        }
    }
}

/// "When is my NOCTIS alarm?"
struct NextAlarmShortcutIntent: AppIntent {
    static var title: LocalizedStringResource = "Next NOCTIS alarm"
    static var description = IntentDescription("Says when your NOCTIS rings next.")
    static var openAppWhenRun: Bool = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let words: String
        if let handler = ShortcutRuntime.nextAlarm {
            words = await handler()
        } else {
            words = await ShortcutRuntime.answerNextAlarm(ShortcutRuntime.coldModel())
        }
        return .result(dialog: IntentDialog(stringLiteral: words))
    }
}

struct NoctisAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSleepShortcutIntent(),
            phrases: [
                "Start sleep on \(.applicationName)",
                "Start \(.applicationName) sleep",
            ],
            shortTitle: "Start sleep",
            systemImageName: "moon.stars.fill"
        )
        AppShortcut(
            intent: EndSleepShortcutIntent(),
            phrases: [
                "End sleep on \(.applicationName)",
                "Stop NOCTIS sleep with \(.applicationName)",
            ],
            shortTitle: "End sleep on NOCTIS",
            systemImageName: "sun.horizon.fill"
        )
        AppShortcut(
            intent: NextAlarmShortcutIntent(),
            phrases: [
                "When is my \(.applicationName) alarm",
                "What time is my \(.applicationName) alarm",
            ],
            shortTitle: "Next alarm",
            systemImageName: "alarm"
        )
    }
}

/// The system's hint that Siri can start the night. It goes away for good once it is closed.
struct StartSleepSiriTip: View {
    @AppStorage("noctis.siriTip.startSleep") private var shown = true

    var body: some View {
        SiriTipView(intent: StartSleepShortcutIntent(), isVisible: $shown)
    }
}
