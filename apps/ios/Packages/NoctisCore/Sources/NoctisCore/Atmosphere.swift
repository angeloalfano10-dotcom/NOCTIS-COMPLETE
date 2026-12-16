import Foundation

/// The faint light behind every screen. It follows the evening: amber at dusk and dawn, blue in the small hours, quiet in
/// the day. Colours stay the site's own (amber `#FFB36B` and the sun gradient's blue `#6F8CFF`); only how much of each, and
/// where it sits, moves through the day.
public struct Glow: Equatable, Sendable {
    /// Amber, 0 to 0.3.
    public var amber: Double
    /// Blue, 0 to 0.3.
    public var blue: Double
    /// Where the amber light sits in the screen, from 0 to 1 across and down. It can sit above the top edge.
    public var amberX: Double
    public var amberY: Double
    public var blueX: Double
    public var blueY: Double
}

public enum Atmosphere {
    private struct Key {
        let minute: Double
        let glow: Glow
    }

    // Midday looks like the Android app's resting glow; the rest of the day leans from there.
    private static let keys: [Key] = [
        Key(minute: 0, glow: Glow(amber: 0.05, blue: 0.13, amberX: 0.90, amberY: -0.04, blueX: 0.15, blueY: 0.02)),
        Key(minute: 300, glow: Glow(amber: 0.07, blue: 0.12, amberX: 0.80, amberY: 0.10, blueX: 0.12, blueY: 0.02)),
        Key(minute: 390, glow: Glow(amber: 0.20, blue: 0.07, amberX: 0.55, amberY: 0.16, blueX: 0.10, blueY: 0.00)),
        Key(minute: 510, glow: Glow(amber: 0.12, blue: 0.07, amberX: 0.80, amberY: 0.00, blueX: -0.05, blueY: 0.03)),
        Key(minute: 780, glow: Glow(amber: 0.09, blue: 0.08, amberX: 0.90, amberY: -0.04, blueX: -0.05, blueY: 0.03)),
        Key(minute: 1020, glow: Glow(amber: 0.13, blue: 0.07, amberX: 0.92, amberY: -0.02, blueX: -0.06, blueY: 0.03)),
        Key(minute: 1170, glow: Glow(amber: 0.20, blue: 0.06, amberX: 0.88, amberY: 0.04, blueX: -0.08, blueY: 0.02)),
        Key(minute: 1320, glow: Glow(amber: 0.10, blue: 0.10, amberX: 0.88, amberY: -0.02, blueX: 0.00, blueY: 0.02)),
        Key(minute: 1440, glow: Glow(amber: 0.05, blue: 0.13, amberX: 0.90, amberY: -0.04, blueX: 0.15, blueY: 0.02)),
    ]

    /// The glow at a minute of the day (0 to 1440), eased between the keys so it never jumps.
    public static func glow(minuteOfDay m: Double) -> Glow {
        let minute = m.truncatingRemainder(dividingBy: 1440) + (m < 0 ? 1440 : 0)
        for i in 1..<keys.count where minute <= keys[i].minute {
            let a = keys[i - 1], b = keys[i]
            let t = (minute - a.minute) / (b.minute - a.minute)
            let e = t * t * (3 - 2 * t)
            func mix(_ x: Double, _ y: Double) -> Double { x + (y - x) * e }
            return Glow(amber: mix(a.glow.amber, b.glow.amber), blue: mix(a.glow.blue, b.glow.blue),
                        amberX: mix(a.glow.amberX, b.glow.amberX), amberY: mix(a.glow.amberY, b.glow.amberY),
                        blueX: mix(a.glow.blueX, b.glow.blueX), blueY: mix(a.glow.blueY, b.glow.blueY))
        }
        return keys[keys.count - 1].glow
    }

    public static func minuteOfDay(_ date: Date, calendar: Calendar = .current) -> Double {
        let c = calendar.dateComponents([.hour, .minute], from: date)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    public static func glow(at date: Date, calendar: Calendar = .current) -> Glow {
        glow(minuteOfDay: minuteOfDay(date, calendar: calendar))
    }
}
