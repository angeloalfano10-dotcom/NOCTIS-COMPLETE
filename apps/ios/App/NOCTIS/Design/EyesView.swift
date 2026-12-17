import SwiftUI
import NoctisCore

/// Draws the two eyes of NOCTIS: white ovals that blink, glance and hop. Never a mouth, eyebrows or pupils.
/// Everything that moves comes from the controller; with Reduce Motion on the eyes stay still.
struct EyesView: View {
    let controller: EyesController
    var color: Color = .white

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase

    private let overscan: CGFloat = 0.25

    var body: some View {
        GeometryReader { geo in
            let inner = geo.size
            let pad = CGSize(width: inner.width * overscan, height: inner.height * overscan)
            TimelineView(.animation(minimumInterval: reduceMotion ? 0.05 : nil, paused: scenePhase != .active)) { timeline in
                Canvas { context, _ in
                    context.translateBy(x: pad.width, y: pad.height)
                    let pose = controller.pose(at: timeline.date.timeIntervalSinceReferenceDate)
                    let domes = EyesLayout.domes(for: pose, width: Double(inner.width), height: Double(inner.height))
                    for d in domes {
                        let box = CGRect(x: d.x, y: d.y, width: d.width, height: d.height)
                        // Soft ovals, as on the device's own screen; a blink squeezes them to a line.
                        context.fill(Path(ellipseIn: box), with: .color(color))
                    }
                }
                .frame(width: inner.width + pad.width * 2, height: inner.height + pad.height * 2)
                .position(x: inner.width / 2, y: inner.height / 2)
            }
        }
        .onAppear { controller.animator.reduceMotion = reduceMotion }
        .onChange(of: reduceMotion) { _, now in controller.animator.reduceMotion = now }
        .accessibilityHidden(true)
    }
}

/// Two eyes that look from side to side: what the app shows while it waits, in place of a spinner.
struct EyesLoader: View {
    var width: CGFloat = 64
    var color: Color = Ink.secondary
    @State private var controller = EyesController(mood: .think, seed: 3)

    var body: some View {
        EyesView(controller: controller, color: color)
            .frame(width: width, height: width * 0.5)
    }
}

/// The two small dots the site puts in front of its first line.
struct EyeDots: View {
    var color: Color = Ink.primary
    var dot: CGFloat = 8

    var body: some View {
        HStack(spacing: dot * 0.55) {
            Circle().fill(color).frame(width: dot, height: dot)
            Circle().fill(color).frame(width: dot, height: dot)
        }
        .accessibilityHidden(true)
    }
}
