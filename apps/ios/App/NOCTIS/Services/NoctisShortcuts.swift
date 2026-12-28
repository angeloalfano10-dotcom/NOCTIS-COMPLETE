import AppIntents
import Foundation
import NoctisCore

/// Connects the App Intents layer to the live `AppModel` when running in-app, without importing Firebase into AppIntents.
@MainActor
enum ShortcutRuntime {
    static var performStartSleep: (@MainActor () async -> Result<String, ShortcutFailure>)?
    static var performEndSleep: (@MainActor () async -> Result<String, ShortcutFailure>)?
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
            let model = AppModel(
                account: ColdLaunchAccount(),
                store: FileLocalStore(),
                secrets: KeychainSecretStore(),
                weather: OpenMeteo(),
                bridges: RelayBridgeProvider()
            )
            await model.start()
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
            let model = AppModel(
                account: ColdLaunchAccount(),
                store: FileLocalStore(),
                secrets: KeychainSecretStore(),
                weather: OpenMeteo(),
                bridges: RelayBridgeProvider()
            )
            await model.start()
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

struct NoctisAppShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: StartSleepShortcutIntent(),
            phrases: [
                "Start sleep on \(.applicationName)",
                "Start NOCTIS sleep with \(.applicationName)",
            ],
            shortTitle: "Start sleep on NOCTIS",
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
    }
}
