import Foundation
import NoctisCore
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Persists the last confirmed next-alarm snapshot into the shared App Group so widgets read cached state
/// without inferring a live connection.
enum SharedSnapshotStore {
    static let widgetKind = "NoctisNextAlarmWidget"

    private static var sharedDefaults: UserDefaults? {
        UserDefaults(suiteName: NextAlarmSnapshot.appGroup)
    }

    static func save(_ snapshot: NextAlarmSnapshot) {
        guard let data = snapshot.encoded(), let defaults = sharedDefaults else { return }
        defaults.set(data, forKey: NextAlarmSnapshot.storageKey)
        #if canImport(WidgetKit)
        WidgetCenter.shared.reloadTimelines(ofKind: widgetKind)
        #endif
    }

    static func load() -> NextAlarmSnapshot {
        guard let data = sharedDefaults?.data(forKey: NextAlarmSnapshot.storageKey) else {
            return NextAlarmSnapshot()
        }
        return NextAlarmSnapshot.decode(data)
    }
}
