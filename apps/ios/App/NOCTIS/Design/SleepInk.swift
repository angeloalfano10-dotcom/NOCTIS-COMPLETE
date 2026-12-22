import SwiftUI
import NoctisCore

/// The colours of the night's phases, from the lamp of being awake down to the deep blue of deep sleep. They are kept apart in
/// lightness as well as hue, so the chart still reads for someone who doesn't see colour well, and every phase also has its
/// own row on the chart.
enum SleepInk {
    static let awake = Color(uiColor: InkUI.dynamic(light: 0xD9740F, dark: 0xFFB36B))
    static let rem = Color(uiColor: InkUI.dynamic(light: 0x7B5CF0, dark: 0xA996FF))
    static let light = Color(uiColor: InkUI.dynamic(light: 0x3E8BF0, dark: 0x6FB0FF))
    static let deep = Color(uiColor: InkUI.dynamic(light: 0x26318F, dark: 0x4A55D9))

    static func color(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake: return awake
        case .rem: return rem
        case .light: return light
        case .deep: return deep
        }
    }

    /// The same phases on the night sky, which is dark in Light mode too.
    static func night(_ stage: SleepStage) -> Color {
        switch stage {
        case .awake: return Color(hex: 0xFFB36B)
        case .rem: return Color(hex: 0xA996FF)
        case .light: return Color(hex: 0x6FB0FF)
        case .deep: return Color(hex: 0x4A55D9)
        }
    }

    /// Room-sound observation colours (sound-only reports without stage claims).
    static func room(_ state: RoomSampleState, onNight: Bool = false) -> Color {
        switch state {
        case .quiet: return onNight ? Color(hex: 0x6FB0FF) : light
        case .disturbed: return onNight ? Ink.lamp : awake
        case .missing: return onNight ? Color.white.opacity(0.22) : Color(uiColor: InkUI.tertiary).opacity(0.35)
        }
    }

    /// The night as a landscape, from the ground up: calm lies low and blue, and only what was louder climbs into the
    /// lamplight. The change of colour sits between the loudest calm reading (0.32) and the softest loud one (0.42).
    static let heat = Gradient(stops: [
        .init(color: Color(hex: 0x1C2F78), location: 0), .init(color: Color(hex: 0x3B62C8), location: 0.18),
        .init(color: Color(hex: 0x6F96EE), location: 0.32), .init(color: Color(hex: 0xC08F95), location: 0.42),
        .init(color: Color(hex: 0xFFB36B), location: 0.54), .init(color: Color(hex: 0xFFD9AE), location: 1),
    ])

    /// The light along the top of that ground.
    static let heatEdge = Gradient(stops: [
        .init(color: Color(hex: 0x8FB6FF), location: 0), .init(color: Color(hex: 0xB9D3FF), location: 0.32),
        .init(color: Color(hex: 0xFFD2A2), location: 0.46), .init(color: Color(hex: 0xFFF1DE), location: 1),
    ])

    /// Top of the chart to bottom.
    static let order: [SleepStage] = SleepStage.allCases.sorted()
}

extension SleepStage {
    /// The name on the chart: short, with the scientific name beside dream sleep, which is what people search for.
    var chartName: String {
        switch self {
        case .awake: return "Awake"
        case .rem: return "REM"
        case .light: return "Light"
        case .deep: return "Deep"
        }
    }

    var longName: String {
        switch self {
        case .rem: return "Active rest"
        default: return title
        }
    }
}
