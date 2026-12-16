import SwiftUI
import NoctisCore

/// Three-quarter view. The glass and rim share a transform so the bevel stays even.
private struct AngledShell: View {
    var body: some View {
        Canvas { context, size in
            let unit = size.width / 100
            context.scaleBy(x: unit, y: unit)
            func polygon(_ points: [CGPoint]) -> Path {
                var path = Path()
                path.addLines(points)
                path.closeSubpath()
                return path
            }
            let side = polygon([CGPoint(x: 67, y: 18), CGPoint(x: 88, y: 13),
                                CGPoint(x: 96, y: 30), CGPoint(x: 96, y: 77),
                                CGPoint(x: 64, y: 92), CGPoint(x: 55, y: 88)])
            context.fill(side, with: .linearGradient(Gradient(colors: [
                Color(hex: 0xA7A5A2), Color(hex: 0xDAD9D6), Color(hex: 0xB9B7B5)
            ]), startPoint: CGPoint(x: 64, y: 38), endPoint: CGPoint(x: 97, y: 44)))
            let top = polygon([CGPoint(x: 14, y: 11), CGPoint(x: 33, y: 6),
                               CGPoint(x: 87, y: 12), CGPoint(x: 89, y: 15),
                               CGPoint(x: 70, y: 23), CGPoint(x: 16, y: 16)])
            context.fill(top, with: .linearGradient(Gradient(colors: [.white, Color(hex: 0xDAD8D4)]),
                startPoint: CGPoint(x: 30, y: 7), endPoint: CGPoint(x: 41, y: 22)))
            for row in 0..<12 {
                for column in 0..<3 {
                    let x = 81 + CGFloat(column) * 1.65 - CGFloat(row) * 0.14
                    let y = 33 + CGFloat(row) * 2.15 + (column == 1 ? 1 : 0)
                    let hole = CGRect(x: x, y: y, width: 0.95, height: 1.42)
                    context.fill(Path(ellipseIn: hole), with: .color(.black.opacity(0.78)))
                }
            }
            context.concatenate(CGAffineTransform(a: 0.61, b: 0.08, c: -0.09, d: 0.74, tx: 13.3, ty: 11))
            let rim = Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 100), cornerRadius: 5)
            context.fill(rim, with: .linearGradient(Gradient(colors: [.white, Color(hex: 0xC8C7C4), .white]),
                startPoint: .zero, endPoint: CGPoint(x: 85, y: 100)))
            let glass = Path(roundedRect: CGRect(x: 2.4, y: 4, width: 95.2, height: 92.5), cornerRadius: 4)
            context.fill(glass, with: .linearGradient(Gradient(colors: [Color(hex: 0x28282A), Color(hex: 0x101012), .black]),
                startPoint: .zero, endPoint: CGPoint(x: 110, y: 94)))
        }
        .shadow(color: .black.opacity(0.18), radius: 10, y: 9)
    }
}

struct DeviceView: View {
    var mood: EyeMood = .rest
    /// Starts with the eyes shut and opens them a moment later.
    var wakeUp = false
    /// Whether it answers touch and tilt. Off for the small ones that are only decoration.
    var interactive = true
    /// Changes whenever the screen wants the eyes to hop (after linking, say).
    var hopSignal = 0
    var bloom: Double = 0.5

    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    @State private var controller: EyesController

    init(mood: EyeMood = .rest, wakeUp: Bool = false, interactive: Bool = true, hopSignal: Int = 0, bloom: Double = 0.5, seed: UInt64 = 1) {
        self.mood = mood
        self.wakeUp = wakeUp
        self.interactive = interactive
        self.hopSignal = hopSignal
        self.bloom = bloom
        _controller = State(initialValue: EyesController(mood: mood, seed: seed, wakeUp: wakeUp))
    }


    var body: some View {
        GeometryReader { geo in
            let side = geo.size.width
            ZStack {
                if BedsideModel.available {
                    TimelineView(.animation(minimumInterval: reduced ? 0.2 : 1.0 / 30, paused: phase != .active)) { timeline in
                        BedsideModel(pose: controller.pose(at: timeline.date.timeIntervalSinceReferenceDate))
                            .frame(width: side, height: side)
                    }
                } else {
                    AngledShell()
                    EyesView(controller: controller, bloom: bloom)
                        .frame(width: side * 0.39, height: side * 0.39)
                        .scaleEffect(x: 0.84, y: 1)
                        .rotationEffect(.degrees(7))
                        .position(x: side * 0.393, y: side * 0.52)
                }
                if interactive {
                    TouchTracker(onMove: { look(at: $0, in: $1) }, onEnd: { lift(travelled: $0) })
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .aspectRatio(0.99, contentMode: .fit)
        .phaseAnimator(reduced || phase != .active ? [false] : [false, true]) { view, high in
            view.offset(y: high && !reduced && phase == .active ? -4 : 0)
        } animation: { _ in
            .easeInOut(duration: 2.8)
        }
        .onAppear {
            controller.animator.reduceMotion = reduced
            controller.setTilt(interactive && !reduced && phase == .active)
        }
        .onChange(of: phase) { _, value in controller.setTilt(interactive && !reduced && value == .active) }
        .onChange(of: reduced) { _, value in
            controller.animator.reduceMotion = value
            controller.setTilt(interactive && !value && phase == .active)
        }
        .onDisappear { controller.setTilt(false) }
        .onChange(of: mood) { _, now in controller.animator.mood = now }
        .onChange(of: hopSignal) { _, _ in controller.hop() }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("NOCTIS")
        .accessibilityHint(interactive ? "Makes its eyes hop" : "")
        .accessibilityAddTraits(interactive ? .isButton : [])
        .accessibilityAction { if interactive { controller.hop() } }
    }

    /// A finger is on the device: the eyes look toward it.
    private func look(at point: CGPoint, in size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let eyes = CGRect(x: size.width * 0.198, y: size.width * 0.325, width: size.width * 0.39, height: size.width * 0.39)
        controller.lookToward(x: Double((point.x - eyes.midX) / size.width * 2.4),
                              y: Double((point.y - eyes.midY) / size.height * 2.4))
    }

    /// The finger is gone. A touch that hardly moved was a tap: the eyes hop.
    private func lift(travelled: CGSize) {
        controller.lookAway()
        if hypot(travelled.width, travelled.height) < 10 { controller.hop() }
    }
}

#if DEBUG
#Preview("Device") {
    ZStack {
        Ink.night.ignoresSafeArea()
        DeviceView(wakeUp: true).padding(40)
    }
}
#endif
