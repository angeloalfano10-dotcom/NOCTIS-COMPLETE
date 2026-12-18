import UIKit

/// Small taps that go with what the hands do. Kept soft: this is a bedside app.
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
}
