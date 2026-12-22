import SwiftUI

/// The little picture of a sound: chimes, birds, rain or waves. It moves only while the sound plays and stops where it is, so
/// four of them cost nothing while they rest. With Reduce Motion it stays still.
struct TonePicture: View {
    let tone: Int
    let playing: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// How far the picture has run, and since when it runs now.
    @State private var ran = 1.4
    @State private var since: Date?

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: since == nil)) { time in
            let t = ran + (since.map { max(0, time.date.timeIntervalSince($0)) } ?? 0)
            Canvas { g, size in
                switch tone {
                case 0: Self.chimes(&g, size, t)
                case 1: Self.birds(&g, size, t)
                case 2: Self.rain(&g, size, t)
                default: Self.waves(&g, size, t)
                }
            }
        }
        .background(LinearGradient(colors: Self.sky(tone), startPoint: .top, endPoint: .bottom))
        .onAppear { run(playing) }
        .onChange(of: playing) { _, now in run(now) }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }

    private func run(_ on: Bool) {
        if on {
            if since == nil && !reduceMotion { since = Date() }
        } else if let from = since {
            ran += max(0, Date().timeIntervalSince(from))
            since = nil
        }
    }

    private static func sky(_ tone: Int) -> [Color] {
        switch tone {
        case 0: return [Color(hex: 0x2B2140), Color(hex: 0x6B4058)]
        case 1: return [Color(hex: 0x2C3E63), Color(hex: 0x9A6A62)]
        case 2: return [Color(hex: 0x1B2436), Color(hex: 0x33475C)]
        default: return [Color(hex: 0x152A45), Color(hex: 0x2C5F78)]
        }
    }

    // MARK: The four pictures

    /// Five tubes on a rail, each swinging at its own pace.
    private static func chimes(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let top = h * 0.14
        var rail = Path()
        rail.move(to: CGPoint(x: w * 0.24, y: top))
        rail.addLine(to: CGPoint(x: w * 0.76, y: top))
        g.stroke(rail, with: .color(Brand.dawn.opacity(0.7)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
        for i in 0..<5 {
            let k = Double(i)
            let x = w * (0.28 + 0.11 * k)
            let long = h * (0.30 + 0.05 * k)
            let swing = sin(t * (2.2 + 0.23 * k) + k * 1.1) * 0.13
            func along(_ d: Double) -> CGPoint { CGPoint(x: x + sin(swing) * d, y: top + cos(swing) * d) }
            var string = Path()
            string.move(to: along(0))
            string.addLine(to: along(h * 0.08))
            g.stroke(string, with: .color(.white.opacity(0.35)), lineWidth: 1)
            var tube = Path()
            tube.move(to: along(h * 0.10))
            tube.addLine(to: along(h * 0.10 + long))
            let shine = Gradient(colors: [Color(hex: 0xFFF0DC), Brand.dawn, Brand.amber])
            g.stroke(tube, with: .linearGradient(shine, startPoint: along(0), endPoint: along(h * 0.10 + long)),
                     style: StrokeStyle(lineWidth: 6, lineCap: .round))
        }
    }

    /// Four birds crossing a morning sky, wings beating.
    private static func birds(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let sun = CGPoint(x: w * 0.72, y: h * 0.60)
        let glow = CGRect(x: sun.x - 44, y: sun.y - 44, width: 88, height: 88)
        g.fill(Path(ellipseIn: glow), with: .radialGradient(Gradient(colors: [Brand.dawn.opacity(0.75), .clear]),
                                                            center: sun, startRadius: 4, endRadius: 44))
        for i in 0..<4 {
            let k = Double(i)
            let along = (0.16 + k * 0.29 + t * (0.045 + 0.006 * k)).truncatingRemainder(dividingBy: 1.2) - 0.1
            let x = along * w
            let y = h * (0.20 + 0.11 * Double((i * 3) % 4)) + sin(t * 1.3 + k * 2) * 3
            let span = 9.0 + 2.5 * Double((i * 2) % 3)
            let beat = sin(t * (7 + k) + k * 1.7) * span * 0.55
            var wings = Path()
            wings.move(to: CGPoint(x: x - span, y: y - beat))
            wings.addQuadCurve(to: CGPoint(x: x, y: y), control: CGPoint(x: x - span * 0.45, y: y - span * 0.5))
            wings.addQuadCurve(to: CGPoint(x: x + span, y: y - beat), control: CGPoint(x: x + span * 0.45, y: y - span * 0.5))
            g.stroke(wings, with: .color(Brand.cream.opacity(0.92)), style: StrokeStyle(lineWidth: 2.2, lineCap: .round, lineJoin: .round))
        }
    }

    /// Slanting rain, and rings where it lands.
    private static func rain(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        for i in 0..<30 {
            let k = Double(i)
            let speed = 0.75 + 0.35 * Double((i * 7) % 5) / 4
            let down = (k * 0.381 + t * speed).truncatingRemainder(dividingBy: 1) * 1.2 - 0.1
            let x = (k * 0.618).truncatingRemainder(dividingBy: 1) * w * 1.1 - down * 10
            let long = 9.0 + 6 * speed
            var drop = Path()
            drop.move(to: CGPoint(x: x, y: down * h))
            drop.addLine(to: CGPoint(x: x - long * 0.16, y: down * h + long))
            g.stroke(drop, with: .color(Color(hex: 0xBFD8F2).opacity(0.25 + 0.4 * (speed - 0.75) / 0.35)),
                     style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
        }
        for i in 0..<4 {
            let k = Double(i)
            let p = (t * 0.8 + k * 0.27).truncatingRemainder(dividingBy: 1)
            let r = 3 + 15 * p
            let c = CGPoint(x: w * (0.18 + 0.22 * k), y: h * (0.62 + 0.06 * Double(i % 2)))
            g.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r * 0.3, width: r * 2, height: r * 0.6)),
                     with: .color(.white.opacity(0.4 * (1 - p))), lineWidth: 1.2)
        }
    }

    /// Three swells, the nearest the slowest and the brightest.
    private static func waves(_ g: inout GraphicsContext, _ size: CGSize, _ t: Double) {
        let w = Double(size.width), h = Double(size.height)
        let colors: [UInt32] = [0x3F7F98, 0x2F6B88, 0x1D4A68]
        for i in 0..<3 {
            let k = Double(i)
            let base = h * (0.34 + 0.15 * k) + sin(t * 0.9 + k) * 4
            var crest = Path()
            var x = 0.0
            while x <= w + 4 {
                let y = base + sin(x / w * (7.5 - k) + t * (1.5 - 0.25 * k) + k * 1.9) * (5 + 1.5 * k)
                let p = CGPoint(x: x, y: y)
                if x == 0 { crest.move(to: p) } else { crest.addLine(to: p) }
                x += 4
            }
            var water = crest
            water.addLine(to: CGPoint(x: w + 4, y: h))
            water.addLine(to: CGPoint(x: 0, y: h))
            water.closeSubpath()
            g.fill(water, with: .color(Color(hex: colors[i]).opacity(0.85)))
            g.stroke(crest, with: .color(.white.opacity(0.28 + 0.12 * k)), lineWidth: 1.4)
        }
    }
}

/// Lays small pieces out in lines, like words: as many to a line as fit.
struct FlowRows: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 320
        return CGSize(width: width, height: places(width, subviews).height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let found = places(bounds.width, subviews)
        for (i, frame) in found.frames.enumerated() {
            subviews[i].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                              proposal: ProposedViewSize(width: frame.width, height: frame.height))
        }
    }

    private func places(_ width: CGFloat, _ subviews: Subviews) -> (frames: [CGRect], height: CGFloat) {
        var frames: [CGRect] = []
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0
        for view in subviews {
            var size = view.sizeThatFits(.unspecified)
            // Wider than the whole line (the largest text sizes): let it wrap.
            if size.width > width { size = view.sizeThatFits(ProposedViewSize(width: width, height: nil)) }
            if x > 0, x + size.width > width {
                x = 0
                y += line + spacing
                line = 0
            }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            line = max(line, size.height)
        }
        return (frames, y + line)
    }
}
