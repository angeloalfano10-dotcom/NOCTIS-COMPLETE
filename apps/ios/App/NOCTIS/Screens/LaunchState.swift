import Foundation

/// Where the main screen can open: its three tabs, and the two pages inside the NOCTIS tab.
enum MainTab: Hashable {
    case tonight, sleep, device
    /// How NOCTIS talks, inside the NOCTIS tab.
    case assistant
    /// Calendar, email and weather, inside the NOCTIS tab.
    case connections

    /// The tab it lives in.
    var tab: MainTab {
        switch self {
        case .assistant, .connections: return .device
        default: return self
        }
    }
}

/// Where a screen opens. Always the plain start in a real build; the debug demo sets it so each screen can be reached
/// directly (for screenshots and for working on one screen).
struct LaunchState {
    var tab: MainTab = .tonight
    var setupStep = 0
    var showsEmail = false
    var showsProfile = false
    var showsPeople = false
    var showsPlace = false
    var showsConsent = false
    var showsDesign = false
    var showsAlarmEditor = false
    var showsAlarmConflict = false

    static var current: LaunchState {
        #if DEBUG
        return Demo.launchState
        #else
        return LaunchState()
        #endif
    }
}
