import SwiftUI
import NoctisCore

private struct NoctisNowKey: EnvironmentKey {
    static let defaultValue: @Sendable (Date) -> Date = { $0 }
}

extension EnvironmentValues {
    /// What time the screens think it is. The real time, except in the debug demo, which pins it so screenshots match.
    var noctisNow: @Sendable (Date) -> Date {
        get { self[NoctisNowKey.self] }
        set { self[NoctisNowKey.self] = newValue }
    }
}

/// What a screen can ask of the app around it: open the profile, the list of people, the weather place, an alarm editor, or another tab.
struct NoctisActions {
    var profile: () -> Void = {}
    var people: () -> Void = {}
    var place: () -> Void = {}
    var tab: (MainTab) -> Void = { _ in }
    var editAlarm: (DeviceAlarm?) -> Void = { _ in }
    /// A new alarm with this hour and minute filled in.
    var newAlarm: (Int, Int) -> Void = { _, _ in }
}

private struct NoctisActionsKey: EnvironmentKey {
    static let defaultValue = NoctisActions()
}

extension EnvironmentValues {
    var noctisActions: NoctisActions {
        get { self[NoctisActionsKey.self] }
        set { self[NoctisActionsKey.self] = newValue }
    }
}

/// True for the page on screen: only it draws NOCTIS in 3D.
private struct ActivePageKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var activePage: Bool {
        get { self[ActivePageKey.self] }
        set { self[ActivePageKey.self] = newValue }
    }
}

/// True for the tab whose page has the world behind it, also while something stands over its words.
private struct WorldPageKey: EnvironmentKey { static let defaultValue = true }

extension EnvironmentValues {
    var worldPage: Bool {
        get { self[WorldPageKey.self] }
        set { self[WorldPageKey.self] = newValue }
    }
}
