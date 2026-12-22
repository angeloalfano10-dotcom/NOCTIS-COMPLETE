import SwiftUI
import NoctisCore

/// The colours of the four kinds of sleep, from the first light of being awake down to the deep blue of deep sleep. They differ in
/// lightness as well as hue, so they still read for someone who doesn't see colour well, and each always has its name beside it.
enum SleepInk {
    static let awake = Color(hex: 0xF4EFE6)
    static let rem = Color(hex: 0xFFB064)
    static let light = Color(hex: 0x8796C9)
    static let deep = Color(hex: 0x4F6FF5)

    static func color(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake: return awake
        case .rem: return rem
        case .light: return light
        case .deep: return deep
        }
    }

    /// Top of the chart to bottom.
    static let order: [SleepStage] = SleepStage.allCases.sorted()
}

extension SleepStage {
    var chartName: String {
        switch self {
        case .awake: return "Awake"
        case .rem: return "REM sleep"
        case .light: return "Light sleep"
        case .deep: return "Deep sleep"
        }
    }

    /// What it does for you, for someone who has never heard of it.
    var about: String {
        switch self {
        case .awake: return "Includes falling asleep. Short wake-ups are normal"
        case .rem: return "When you dream most. Helps memory and mood"
        case .light: return "The biggest part of every normal night"
        case .deep: return "When your body recovers. Mostly early in the night"
        }
    }
}
