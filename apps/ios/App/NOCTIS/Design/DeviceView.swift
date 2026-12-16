import SwiftUI
import NoctisCore

/// Where the parts of NOCTIS sit in its drawing, as fractions of the drawing's width (x) and height (y). The front is a
/// little wider than tall, as on the real one, with the top of the box just in view.
enum CaseShape {
    static let aspect: CGFloat = 0.99
    static let frontX: ClosedRange<CGFloat> = 0.05...0.95
    static let frontY: ClosedRange<CGFloat> = 0.13...0.935
    static let topY: CGFloat = 0.06
    /// The white rim around the glass, as a fraction of the width.
    static let rim: CGFloat = 0.045
    static let corner: CGFloat = 0.05

    static func front(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        CGRect(x: w * frontX.lowerBound, y: h * frontY.lowerBound,
               width: w * (frontX.upperBound - frontX.lowerBound), height: h * (frontY.upperBound - frontY.lowerBound))
    }

    static func glass(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        front(w, h).insetBy(dx: w * rim, dy: w * rim)
    }

    /// Where the eyes sit: centred across the glass, a touch below its middle, as on the device.
    static func eyes(_ w: CGFloat, _ h: CGFloat) -> CGRect {
        let g = glass(w, h)
        let side = g.width * 0.52
        return CGRect(x: g.midX - side / 2, y: g.minY + g.height * 0.52 - side / 2, width: side, height: side)
    }
}

/// NOCTIS from the front, drawn the way it really looks: a box of white plastic with softly rounded edges, the top just in
/// view with the microphone hole in it, and a black glass screen almost edge to edge, set in a thin white rim that catches
/// the light along its lower edge.
struct DeviceCase: View {
    /// The lit white, the white in its own light, and the soft grey of its shadows.
    private static let tones = (light: Color(hex: 0xF7F6F3), mid: Color(hex: 0xEAE8E4), grain: Color(hex: 0x9C978F))

    var body: some View {
        let tones = Self.tones
        Canvas { context, size in
            let w = size.width, h = size.height
            /// How much fine detail the size can carry: little on a small card, all of it on the welcome screen.
            let fine = min(max((w - 70) / 150, 0), 1)
            let front = CaseShape.front(w, h)
            let corner = w * CaseShape.corner

            // MARK: The table

            let floor = CGRect(x: front.minX - w * 0.02, y: front.maxY - h * 0.035, width: front.width + w * 0.04, height: h * 0.07)
            context.fill(Path(ellipseIn: floor), with: .radialGradient(
                Gradient(colors: [Color.black.opacity(0.32), .clear]),
                center: CGPoint(x: floor.midX, y: floor.midY), startRadius: 0, endRadius: floor.width * 0.5))

            // MARK: The top, just in view

            let topRect = CGRect(x: front.minX, y: h * CaseShape.topY, width: front.width, height: front.minY - h * CaseShape.topY + corner * 2)
            let top = Path(roundedRect: topRect, cornerRadius: corner, style: .continuous)
            context.fill(top, with: .linearGradient(
                Gradient(colors: [tones.light.opacity(0.92), tones.light]),
                startPoint: CGPoint(x: 0, y: topRect.minY), endPoint: CGPoint(x: 0, y: front.minY)))
            context.drawLayer { layer in
                layer.clip(to: top)
                // The far edge turns away from the light.
                layer.fill(top, with: .linearGradient(Gradient(colors: [Color.black.opacity(0.12), .clear]),
                                                     startPoint: CGPoint(x: 0, y: topRect.minY), endPoint: CGPoint(x: 0, y: topRect.minY + h * 0.02)))
            }
            // The microphone, a small hole in the top.
            let mic = CGRect(x: front.midX + front.width * 0.08 - w * 0.009, y: (topRect.minY + front.minY) / 2 - w * 0.0045,
                             width: w * 0.018, height: w * 0.009)
            context.fill(Path(ellipseIn: mic), with: .color(tones.grain.opacity(0.9)))
            context.fill(Path(ellipseIn: mic.offsetBy(dx: 0, dy: -mic.height * 0.35).insetBy(dx: mic.width * 0.1, dy: mic.height * 0.2)),
                         with: .color(Color.black.opacity(0.6)))

            // MARK: The front

            let face = Path(roundedRect: front, cornerRadius: corner, style: .continuous)
            context.fill(face, with: .linearGradient(
                Gradient(stops: [.init(color: tones.light, location: 0), .init(color: tones.mid, location: 0.55),
                                 .init(color: tones.mid, location: 1)]),
                startPoint: CGPoint(x: 0, y: front.minY), endPoint: CGPoint(x: 0, y: front.maxY)))
            context.drawLayer { layer in
                layer.clip(to: face)
                // The faint layer lines of the print.
                if fine > 0.4 {
                    let step = max(1.4, h * 0.006)
                    var lines = Path()
                    var y = front.minY + step
                    while y < front.maxY {
                        lines.move(to: CGPoint(x: front.minX, y: y))
                        lines.addLine(to: CGPoint(x: front.maxX, y: y))
                        y += step
                    }
                    layer.stroke(lines, with: .color(tones.grain.opacity(0.05 * fine)), lineWidth: 0.5)
                }
                // Light from the upper left: the right side and the bottom turn away from it.
                layer.fill(face, with: .linearGradient(
                    Gradient(stops: [.init(color: Color.black.opacity(0.06), location: 0), .init(color: .clear, location: 0.12),
                                     .init(color: .clear, location: 0.84), .init(color: Color.black.opacity(0.12), location: 1)]),
                    startPoint: CGPoint(x: front.minX, y: 0), endPoint: CGPoint(x: front.maxX, y: 0)))
                layer.fill(face, with: .linearGradient(Gradient(colors: [.clear, Color.black.opacity(0.10)]),
                                                     startPoint: CGPoint(x: 0, y: front.midY), endPoint: CGPoint(x: 0, y: front.maxY)))
            }
            // A hairline around the white, so it holds its shape on a white page.
            context.stroke(top, with: .color(Color.black.opacity(0.07)), lineWidth: 0.5)
            context.stroke(face, with: .color(Color.black.opacity(0.09)), lineWidth: 0.5)
            // The edge between the top and the front catches the light.
            var edge = Path()
            edge.move(to: CGPoint(x: front.minX + corner, y: front.minY + 0.4))
            edge.addLine(to: CGPoint(x: front.maxX - corner, y: front.minY + 0.4))
            context.stroke(edge, with: .color(Color.white.opacity(0.5)), lineWidth: max(0.6, w * 0.0025))

            // MARK: The glass

            let glassRect = CaseShape.glass(w, h)
            let glassCorner = corner * 0.45
            // The rim's inner edge: in shadow above the glass, catching the light below it.
            let above = glassRect.insetBy(dx: -w * 0.004, dy: -w * 0.004).offsetBy(dx: 0, dy: -w * 0.002)
            context.fill(Path(roundedRect: above, cornerRadius: glassCorner + w * 0.004, style: .continuous),
                         with: .color(tones.grain.opacity(0.55)))
            let below = glassRect.insetBy(dx: -w * 0.002, dy: 0).offsetBy(dx: 0, dy: w * 0.004)
            context.fill(Path(roundedRect: below, cornerRadius: glassCorner, style: .continuous),
                         with: .color(Color.white.opacity(0.45)))
            let glass = Path(roundedRect: glassRect, cornerRadius: glassCorner, style: .continuous)
            context.fill(glass, with: .linearGradient(
                Gradient(colors: [Color(hex: 0x0F0F10), Color(hex: 0x050505)]),
                startPoint: CGPoint(x: 0, y: glassRect.minY), endPoint: CGPoint(x: 0, y: glassRect.maxY)))
            context.drawLayer { layer in
                layer.clip(to: glass)
                // A window across the room, softly reflected on the right.
                let band = CGRect(x: glassRect.minX + glassRect.width * 0.66, y: glassRect.minY, width: glassRect.width * 0.24, height: glassRect.height)
                layer.fill(Path(band), with: .linearGradient(
                    Gradient(colors: [Color.white.opacity(0), Color.white.opacity(0.035), Color.white.opacity(0)]),
                    startPoint: CGPoint(x: band.minX, y: 0), endPoint: CGPoint(x: band.maxX, y: 0)))
                // The glass sits a little below the rim: a thin shadow along its top.
                layer.fill(Path(CGRect(x: glassRect.minX, y: glassRect.minY, width: glassRect.width, height: max(1, w * 0.012))),
                           with: .linearGradient(Gradient(colors: [Color.black.opacity(0.85), .clear]),
                                                 startPoint: CGPoint(x: 0, y: glassRect.minY),
                                                 endPoint: CGPoint(x: 0, y: glassRect.minY + max(1, w * 0.012))))
            }
            context.stroke(glass, with: .color(Color.white.opacity(0.07)), lineWidth: 0.5)
        }
        .accessibilityHidden(true)
    }
}

/// NOCTIS itself, on screen. The eyes follow a finger on it and the phone's tilt, and a tap makes them hop.
struct DeviceView: View {
    var mood: EyeMood = .rest
    /// Starts with the eyes shut and opens them a moment later.
    var wakeUp = false
    /// Whether it answers touch and tilt. Off for the small ones that are only decoration.
    var interactive = true
    /// Changes whenever the screen wants the eyes to hop (after linking, say).
    var hopSignal = 0
    var bloom: Double = 0.5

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
            let eyes = CaseShape.eyes(geo.size.width, geo.size.height)
            ZStack {
                DeviceCase()
                EyesView(controller: controller, bloom: bloom)
                    .frame(width: eyes.width, height: eyes.height)
                    .position(x: eyes.midX, y: eyes.midY)
                if interactive {
                    TouchTracker(onMove: { look(at: $0, in: $1) }, onEnd: { lift(travelled: $0) })
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .aspectRatio(CaseShape.aspect, contentMode: .fit)
        .onAppear { controller.setTilt(interactive) }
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
        let eyes = CaseShape.eyes(size.width, size.height)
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
