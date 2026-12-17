import AppIntents
import Foundation
import NoctisCore

/// What the Start sleep control on the Lock Screen and in Control Centre does: opens NOCTIS and starts the night. Built into
/// the app and the widgets both, as Apple asks for an action that opens the app; the app picks the ask up as it opens.
struct StartSleepIntent: AppIntent {
    static let pendingKey = "noctis.widgetPending"
    static let pendingAtKey = "noctis.widgetPendingAt"

    static var title: LocalizedStringResource = "Start sleep"
    static var description = IntentDescription("Opens NOCTIS and starts tonight’s sleep.")
    static var openAppWhenRun: Bool = true

    init() {}

    func perform() async throws -> some IntentResult {
        let defaults = UserDefaults(suiteName: NextAlarmSnapshot.appGroup)
        defaults?.set(WidgetLink.startSleep.rawValue, forKey: Self.pendingKey)
        defaults?.set(Date().timeIntervalSince1970, forKey: Self.pendingAtKey)
        return .result()
    }
}
