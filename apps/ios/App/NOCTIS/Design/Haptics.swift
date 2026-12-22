import CoreHaptics
import UIKit

/// Everything the hand feels. One vocabulary for the whole app, so the same thing always feels the same:
///   tap       a button gives          selection  a choice moves           tick/hour   a dial passes a mark
///   land      something comes to rest  bloom      something opens          success     NOCTIS has confirmed it
///   warning   look again               error      that wasn't right        liftOff     the night begins
/// Kept soft: this is a bedside app.
@MainActor
enum Haptics {
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let soft = UIImpactFeedbackGenerator(style: .soft)
    private static let selectionGenerator = UISelectionFeedbackGenerator()
    private static let notification = UINotificationFeedbackGenerator()

    /// A press on a button.
    static func tap() { light.impactOccurred(intensity: 0.6) }
    /// The eyes landing after a hop.
    static func land() { soft.impactOccurred(intensity: 0.9) }
    /// A digit, or a choice moving.
    static func selection() { selectionGenerator.selectionChanged() }
    static func success() { notification.notificationOccurred(.success) }
    static func warning() { notification.notificationOccurred(.warning) }
    static func error() { notification.notificationOccurred(.error) }

    private static let medium = UIImpactFeedbackGenerator(style: .medium)
    private static let heavy = UIImpactFeedbackGenerator(style: .heavy)
    private static let rigid = UIImpactFeedbackGenerator(style: .rigid)

    /// A poke at NOCTIS: a giggle is a flick, and each step crosser hits harder, until a furious NOCTIS rumbles.
    static func poke(_ level: NoctisScene.Temper) {
        switch level {
        case .giggle: light.impactOccurred(intensity: 0.7)
        case .hey: medium.impactOccurred(intensity: 0.7)
        case .annoyed: medium.impactOccurred(intensity: 1)
        case .angry: heavy.impactOccurred(intensity: 0.9)
        case .furious:
            rigid.impactOccurred(intensity: 1)
            for (i, k) in [0.8, 0.6, 0.9, 0.5].enumerated() {
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.07 * Double(i + 1)) { heavy.impactOccurred(intensity: k) }
            }
        }
    }

    // MARK: - Composed feelings

    /// A dial passing a small mark: dry and tiny, so fifty of them in a row still feel good.
    static func tick() {
        if !HapticComposer.shared.play([.init(at: 0, 0.34, 0.72)]) { selectionGenerator.selectionChanged() }
    }

    /// A dial passing a whole hour: the same mark with some body under it.
    static func hour() {
        if !HapticComposer.shared.play([.init(at: 0, 0.72, 0.5), .init(at: 0.012, 0.3, 0.1, lasts: 0.05)]) {
            light.impactOccurred(intensity: 0.9)
        }
    }

    /// Something opens or arrives: a soft swell with a point at the end.
    static func bloom() {
        if !HapticComposer.shared.play([.init(at: 0, 0.32, 0.1, lasts: 0.16), .init(at: 0.15, 0.5, 0.45)]) {
            soft.impactOccurred(intensity: 0.6)
        }
    }

    /// NOCTIS opens its eyes: two slow beats, like something small waking up.
    static func heartbeat() {
        if !HapticComposer.shared.play([.init(at: 0, 0.55, 0.12), .init(at: 0.14, 0.32, 0.08)]) {
            soft.impactOccurred(intensity: 0.7)
        }
    }

    /// The night begins: a crouch, a push off the stone, and a long rumble that thins out into nothing.
    static func liftOff() {
        let trail = (0..<9).map { i in
            HapticComposer.Beat(at: 0.30 + Double(i) * 0.1, Float(0.62 * pow(0.72, Double(i))), 0.08, lasts: 0.1)
        }
        if !HapticComposer.shared.play([.init(at: 0, 0.4, 0.15), .init(at: 0.24, 1, 0.35)] + trail) {
            heavy.impactOccurred(intensity: 0.9)
        }
    }

    /// One reading of the night, felt: `level` from 0 (silent) to 1 (loud).
    static func room(_ level: Double) {
        let k = Float(min(max(level, 0), 1))
        if !HapticComposer.shared.play([.init(at: 0, 0.12 + 0.85 * k, 0.1 + 0.6 * k)]) {
            light.impactOccurred(intensity: CGFloat(0.2 + 0.8 * k))
        }
    }
}

/// Plays small composed patterns on the Taptic Engine. The engine starts when first needed and stops by itself; when a phone has
/// none, `play` says so and the caller falls back to a plain tap.
@MainActor
final class HapticComposer {
    static let shared = HapticComposer()

    /// One moment of a pattern: a point, or with `lasts` a short hum.
    struct Beat {
        let at: TimeInterval
        let intensity: Float
        let sharpness: Float
        let lasts: TimeInterval?

        init(at: TimeInterval, _ intensity: Float, _ sharpness: Float, lasts: TimeInterval? = nil) {
            self.at = at
            self.intensity = intensity
            self.sharpness = sharpness
            self.lasts = lasts
        }
    }

    private let supported = CHHapticEngine.capabilitiesForHardware().supportsHaptics
    private var engine: CHHapticEngine?

    private func ready() -> CHHapticEngine? {
        guard supported else { return nil }
        if let engine { return engine }
        guard let made = try? CHHapticEngine() else { return nil }
        made.playsHapticsOnly = true
        made.isAutoShutdownEnabled = true
        made.resetHandler = { Task { @MainActor in HapticComposer.shared.engine = nil } }
        engine = made
        return made
    }

    @discardableResult
    func play(_ beats: [Beat]) -> Bool {
        guard let engine = ready() else { return false }
        let events = beats.map { beat in
            CHHapticEvent(eventType: beat.lasts == nil ? .hapticTransient : .hapticContinuous,
                          parameters: [CHHapticEventParameter(parameterID: .hapticIntensity, value: beat.intensity),
                                       CHHapticEventParameter(parameterID: .hapticSharpness, value: beat.sharpness)],
                          relativeTime: beat.at, duration: beat.lasts ?? 0)
        }
        do {
            // Starting an engine that is running does nothing; one that shut itself down comes back.
            try engine.start()
            let player = try engine.makePlayer(with: CHHapticPattern(events: events, parameters: []))
            try player.start(atTime: CHHapticTimeImmediate)
            return true
        } catch {
            self.engine = nil
            return false
        }
    }
}
