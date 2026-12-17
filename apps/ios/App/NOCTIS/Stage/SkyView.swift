import SwiftUI
import NoctisCore

/// The sky behind every page, drawn live: its colours follow the sun's real height minute by minute, the sun or the moon (in
/// its real phase) walks the dotted arc, and the weather is drawn over it: clouds, fog, rain, snow and a storm's flashes.
/// `front` draws only the drops and flakes that fall in front of NOCTIS.
struct SkyView: View {
    enum Layer { case back, front }

    let fade: SkyFade
    let place: (lat: Double, lon: Double)?
    var layer: Layer = .back
    /// Draw the sky of another moment (the Sleep page shows last night's) instead of now.
    var fixedTime: Date?

    @Environment(\.noctisNow) private var adjustNow
    @Environment(\.accessibilityReduceMotion) private var systemReduceMotion

    /// Still with Reduce Motion, and in the demo: the screenshot tests wait for the app to be idle before each step, and a
    /// sky that never stops moving never is.
    private var reduceMotion: Bool {
        #if DEBUG
        if Demo.scenario != nil { return true }
        #endif
        return systemReduceMotion
    }

    var body: some View {
        let now = Date()
        let look = fade.look(at: fixedTime ?? adjustNow(now), clock: now, lat: place?.lat, lon: place?.lon)
        TimelineView(.animation(minimumInterval: interval(look, at: now), paused: false)) { context in
            Canvas(rendersAsynchronously: false) { g, size in
                let date = context.date
                let sunDate = fixedTime ?? adjustNow(date)
                let look = fade.look(at: sunDate, clock: date, lat: place?.lat, lon: place?.lon)
                let painter = SkyPainter(g: g, size: size, look: look, sunDate: sunDate,
                                         t: reduceMotion ? 0 : date.timeIntervalSinceReferenceDate,
                                         still: reduceMotion)
                switch layer {
                case .back: painter.paintBack()
                case .front: painter.paintFront()
                }
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// Smooth motion while something moves; a slow tick for a still sky (the colours change too slowly to see between ticks).
    private func interval(_ look: SkyLook, at now: Date) -> Double {
        if fade.isFading(at: now) { return 1.0 / 30 }
        if reduceMotion { return 20 }
        let moving = look.rain > 0.01 || look.snow > 0.01 || look.lightning
        if layer == .front { return look.fog > 0.01 ? 1.0 / 30 : 20 }
        if moving || look.clouds > 0.3 || look.fog > 0.01 { return 1.0 / 30 }
        return look.stars > 0.05 ? 1.0 / 8 : 1.0 / 2
    }
}

/// A small repeatable random: the same stars, clouds and drops in the same places every frame.
private struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407 }
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

private struct SkyPainter {
    let g: GraphicsContext
    let size: CGSize
    let look: SkyLook
    let sunDate: Date
    /// Seconds, for everything that moves.
    let t: Double
    let still: Bool

    private var w: Double { size.width }
    private var h: Double { size.height }
    /// Points per point of the 402-wide page the design was drawn on.
    private var s: Double { size.width / 402 }

    // MARK: Behind NOCTIS

    func paintBack() {
        gradient()
        stars()
        arc()
        body()
        clouds()
        fog(front: false)
        rain(count: 150, alpha: 0.16, length: 14, width: 0.6, seed: 3, speed: 0.9)
        rain(count: 90, alpha: 0.22, length: 22, width: 0.8, seed: 9, speed: 1.2)
        snow(count: 70, radius: 1.1...2.3, seed: 5)
        snow(count: 26, radius: 2...3.2, seed: 11, speed: 1.3)
        lightning()
    }

    // MARK: In front of NOCTIS

    /// Only a thin mist goes in front: rain and snow fall behind NOCTIS, never across its face.
    func paintFront() {
        fog(front: true)
    }

    // MARK: Parts

    private func gradient() {
        let stops = look.gradient.enumerated().map { i, c in
            Gradient.Stop(color: c.color, location: Double(i) / Double(max(look.gradient.count - 1, 1)))
        }
        g.fill(Path(CGRect(origin: .zero, size: size)),
               with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
    }

    private func stars() {
        guard look.stars > 0.01 else { return }
        var r = Seeded(17)
        for i in 0..<150 {
            let x = r.next() * w
            let y = pow(r.next(), 1.35) * h * 0.6
            let size = r.range(0.5, 1.5) * s * (i % 23 == 0 ? 1.7 : 1)
            let speed = r.range(0.4, 1.4), phase = r.range(0, 6.28)
            let twinkle = still ? 0.8 : 0.62 + 0.38 * sin(t * speed + phase)
            // Fewer stars near the horizon, where the sky is lighter.
            let alpha = look.stars * twinkle * (1 - y / (h * 0.75)) * (i % 23 == 0 ? 1 : 0.8)
            g.fill(Path(ellipseIn: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size)),
                   with: .color(.white.opacity(alpha)))
        }
    }

    private func arc() {
        let alpha = 0.32 * (1 - 0.55 * look.clouds) * (1 - 0.6 * look.fog)
        guard alpha > 0.02 else { return }
        for i in 0...70 {
            let p = SkyArc.point(Double(i) / 70)
            let d = 1.5 * s
            g.fill(Path(ellipseIn: CGRect(x: p.x * w - d / 2, y: p.y * h - d / 2, width: d, height: d)),
                   with: .color(.white.opacity(alpha)))
        }
    }

    private func body() {
        // Behind thick cloud there is no sun or moon to see, not even a pale disc.
        let a = Sky.smooth((look.bodyClarity - 0.3) / 0.4)
        guard a > 0.01 else { return }
        let p = SkyArc.point(look.arcProgress)
        let c = CGPoint(x: p.x * w, y: p.y * h)
        if look.isDay {
            let low = 1 - Sky.smooth((look.sunElevation - 2) / 16)
            let core = SkyColor(0xFFF8EC).mixed(with: SkyColor(0xFFC27A), low)
            let halo = SkyColor(0xFFF1D6).mixed(with: SkyColor(0xFFB36B), low)
            glow(at: c, radius: 150 * s, color: halo.color, alpha: 0.55 * a)
            glow(at: c, radius: 54 * s, color: core.color, alpha: 0.75 * a)
            let r = 21 * s
            g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)), with: .color(core.color.opacity(a)))
        } else {
            glow(at: c, radius: 90 * s, color: Color(hex: 0xDCE3FF), alpha: 0.22 * a)
            moon(at: c, radius: 16 * s, alpha: a)
        }
    }

    /// The moon in tonight's real phase, with the faint rest of its disc.
    private func moon(at c: CGPoint, radius r: Double, alpha: Double) {
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r))
        g.fill(disc, with: .color(Color(hex: 0xF2EEE7).opacity(0.12 * alpha)))
        let age = MoonPhase.age(at: sunDate)
        let waxing = age < 0.5
        let k = cos(2 * .pi * age)          // 1 new, -1 full
        let gibbous = k < 0
        let rx = r * abs(k)
        var lit = Path()
        let side: Double = waxing ? 1 : -1
        lit.move(to: CGPoint(x: c.x, y: c.y - r))
        // The lit limb, round the outside of the disc.
        lit.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: !waxing)
        // Back up along the line between day and night on the moon.
        let tx = side * (gibbous ? -1 : 1)
        for i in 0...24 {
            let th = Double(i) / 24 * .pi
            lit.addLine(to: CGPoint(x: c.x + tx * rx * sin(th), y: c.y + r * cos(th)))
        }
        lit.closeSubpath()
        g.fill(lit, with: .color(Color(hex: 0xF4F0E8).opacity(alpha)))
    }

    private func glow(at c: CGPoint, radius: Double, color: Color, alpha: Double) {
        let rect = CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)
        g.fill(Path(ellipseIn: rect), with: .radialGradient(
            Gradient(colors: [color.opacity(alpha), color.opacity(alpha * 0.35), color.opacity(0)]),
            center: c, startRadius: 0, endRadius: radius))
    }

    private func clouds() {
        guard look.clouds > 0.05 else { return }
        // Clouds take the sky's own light: white by day, blue-grey at night, slate in a storm.
        let dayness = Sky.smooth((look.sunElevation + 6) / 12)
        let lit = SkyColor(0xFFFFFF).mixed(with: look.gradient[1].mixed(with: SkyColor(0x8C93A8), 0.5), 1 - dayness)
        let dark = SkyColor(0x5F6573).mixed(with: SkyColor(0x2A2E3A), 1 - dayness)
        let base = lit.mixed(with: dark, look.cloudDarkness)
        let count = Int((look.clouds * 9).rounded(.up)) + (look.clouds > 0.9 ? 4 : 0)
        var r = Seeded(29)
        for i in 0..<count {
            let speed = r.range(2.5, 6) * s
            let span = w + 420 * s
            let x0 = r.next() * span
            let x = (x0 + (still ? 0 : t * speed)).truncatingRemainder(dividingBy: span) - 210 * s
            let y = r.range(0.04, look.clouds > 0.9 ? 0.5 : 0.36) * h
            let scale = r.range(0.7, 1.25) * s * (look.clouds > 0.9 ? 1.35 : 1)
            let shade = base.mixed(with: SkyColor(0xFFFFFF), (i % 3 == 0 ? 0.12 : 0) * (1 - look.cloudDarkness))
            let alpha = (look.clouds > 0.9 ? 0.9 : 0.8) * min(1, look.clouds * 1.6)
            puffCluster(at: CGPoint(x: x, y: y), scale: scale, color: shade.color, alpha: alpha, seed: UInt64(i + 40))
        }
    }

    /// One cloud: a few soft round puffs, flat at the bottom.
    private func puffCluster(at c: CGPoint, scale: Double, color: Color, alpha: Double, seed: UInt64) {
        var r = Seeded(seed)
        let puffs = 6
        for i in 0..<puffs {
            let dx = (Double(i) - Double(puffs - 1) / 2) * 26 * scale + r.range(-8, 8) * scale
            let rad = (i == 2 || i == 3 ? r.range(42, 56) : r.range(26, 40)) * scale
            let dy = -rad * 0.35
            let center = CGPoint(x: c.x + dx, y: c.y + dy)
            let rect = CGRect(x: center.x - rad, y: center.y - rad, width: 2 * rad, height: 2 * rad)
            g.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(stops: [.init(color: color.opacity(alpha), location: 0),
                                 .init(color: color.opacity(alpha * 0.85), location: 0.45),
                                 .init(color: color.opacity(0), location: 1)]),
                center: center, startRadius: 0, endRadius: rad))
        }
    }

    private func fog(front: Bool) {
        guard look.fog > 0.01 else { return }
        let color = look.gradient[2].mixed(with: SkyColor(0xFFFFFF), 0.55).color
        if !front {
            g.fill(Path(CGRect(x: 0, y: h * 0.25, width: w, height: h * 0.75)),
                   with: .linearGradient(Gradient(colors: [color.opacity(0), color.opacity(0.45 * look.fog)]),
                                         startPoint: CGPoint(x: 0, y: h * 0.25), endPoint: CGPoint(x: 0, y: h * 0.6)))
        }
        var r = Seeded(front ? 61 : 53)
        for _ in 0..<(front ? 3 : 5) {
            let speed = r.range(3, 7) * s
            let bw = r.range(1.1, 1.7) * w
            let span = w + bw
            let x = (r.next() * span + (still ? 0 : t * speed)).truncatingRemainder(dividingBy: span) - bw / 2
            let y = (front ? r.range(0.5, 0.62) : r.range(0.3, 0.55)) * h
            let bh = r.range(50, 90) * s
            let rect = CGRect(x: x - bw / 2, y: y - bh / 2, width: bw, height: bh)
            g.fill(Path(ellipseIn: rect), with: .radialGradient(
                Gradient(colors: [color.opacity((front ? 0.3 : 0.4) * look.fog), color.opacity(0)]),
                center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endRadius: bw / 2))
        }
    }

    private func rain(count: Int, alpha: Double, length: Double, width: Double, seed: UInt64, speed: Double = 1) {
        guard look.rain > 0.01 else { return }
        var r = Seeded(seed)
        let n = Int(Double(count) * look.rain)
        let wind = 0.16
        var path = Path()
        for _ in 0..<n {
            let v = r.range(780, 1000) * s * speed
            let x0 = r.next() * (w + 80 * s)
            let y0 = r.next() * (h + 60 * s)
            let y = (y0 + (still ? 0 : t * v)).truncatingRemainder(dividingBy: h + 60 * s) - 30 * s
            let x = (x0 - (y + 30 * s) * wind).truncatingRemainder(dividingBy: w + 80 * s)
            let len = length * s * r.range(0.7, 1.2)
            path.move(to: CGPoint(x: x, y: y))
            path.addLine(to: CGPoint(x: x - len * wind, y: y + len))
        }
        g.stroke(path, with: .color(.white.opacity(alpha * (0.6 + 0.4 * look.rain))),
                 style: StrokeStyle(lineWidth: width * s, lineCap: .round))
    }

    private func snow(count: Int, radius: ClosedRange<Double>, seed: UInt64, speed: Double = 1) {
        guard look.snow > 0.01 else { return }
        var r = Seeded(seed)
        let n = Int(Double(count) * look.snow)
        for _ in 0..<n {
            let v = r.range(26, 52) * s * speed
            let x0 = r.next() * w
            let y0 = r.next() * (h + 20 * s)
            let sway = r.range(8, 18) * s, swaySpeed = r.range(0.4, 0.9), phase = r.range(0, 6.28)
            let y = (y0 + (still ? 0 : t * v)).truncatingRemainder(dividingBy: h + 20 * s) - 10 * s
            let x = x0 + (still ? 0 : sway * sin(t * swaySpeed + phase))
            let rad = r.range(radius.lowerBound, radius.upperBound) * s
            g.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: 2 * rad, height: 2 * rad)),
                   with: .color(.white.opacity(0.85 * look.snow)))
        }
    }

    /// A storm's flash every nine seconds or so, with a fork of lightning. Not drawn with Reduce Motion on.
    private func lightning() {
        guard look.lightning, !still else { return }
        let period = 9.0
        let cycle = floor(t / period)
        let phase = t - cycle * period
        let flash: Double
        switch phase {
        case 0..<0.09: flash = 1
        case 0.09..<0.16: flash = 0.25
        case 0.16..<0.24: flash = 0.7
        case 0.24..<0.6: flash = 0.7 * (1 - (phase - 0.24) / 0.36)
        default: flash = 0
        }
        guard flash > 0 else { return }
        g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(hex: 0xDDE4FF).opacity(0.22 * flash)))
        var r = Seeded(UInt64(cycle) &+ 101)
        var p = CGPoint(x: w * r.range(0.6, 0.85), y: h * 0.06)
        var bolt = Path()
        bolt.move(to: p)
        while p.y < h * r.range(0.3, 0.4) {
            p = CGPoint(x: p.x + r.range(-16, 16) * s, y: p.y + r.range(12, 26) * s)
            bolt.addLine(to: p)
        }
        var lit = g
        lit.addFilter(.shadow(color: Color(hex: 0xBFCBFF).opacity(0.9 * flash), radius: 10 * s))
        lit.stroke(bolt, with: .color(.white.opacity(flash)), style: StrokeStyle(lineWidth: 1.8 * s, lineCap: .round, lineJoin: .round))
    }
}
