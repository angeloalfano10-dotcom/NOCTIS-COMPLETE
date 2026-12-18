import SwiftUI
import UIKit
import NoctisCore

// The mockup's sky, drawn the same way in the app (moving) and in the widgets (still). Kept free of the app's own types so
// the widget extension can draw it too.

extension SkyColor {
    var color: Color { Color(.sRGB, red: r, green: g, blue: b, opacity: 1) }
    var uiColor: UIColor { UIColor(red: CGFloat(r), green: CGFloat(g), blue: CGFloat(b), alpha: 1) }
}

extension Color {
    /// 0xRRGGBB, for the sky's fixed colours.
    init(skyHex hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB, red: Double((hex >> 16) & 0xFF) / 255, green: Double((hex >> 8) & 0xFF) / 255, blue: Double(hex & 0xFF) / 255,
                  opacity: alpha)
    }
}

/// A small repeatable random: the same stars, clouds and drops in the same places every frame.
struct Seeded {
    private var state: UInt64
    init(_ seed: UInt64) { state = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407 }
    mutating func next() -> Double {
        state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
        return Double(state >> 11) / Double(1 << 53)
    }
    mutating func range(_ a: Double, _ b: Double) -> Double { a + (b - a) * next() }
}

/// One of the mockup's clouds: an ellipse in the 402-point page, its colour, how opaque it is and its tilt in degrees.
struct CloudSpec {
    let x, y, w, h: Double
    let rgb: (Double, Double, Double)
    let alpha: Double
    let tilt: Double

    init(_ x: Double, _ y: Double, _ w: Double, _ h: Double, _ rgb: (Double, Double, Double), _ alpha: Double, _ tilt: Double) {
        self.x = x; self.y = y; self.w = w; self.h = h; self.rgb = rgb; self.alpha = alpha; self.tilt = tilt
    }

    var color: SkyColor { SkyColor(r: rgb.0 / 255, g: rgb.1 / 255, b: rgb.2 / 255) }
}

/// The mockup's clouds, scene by scene (app-sora-weather and day-to-night, 17 Dec 2026).
enum Clouds {
    static let white = (255.0, 255.0, 255.0)
    static let midday = [CloudSpec(-50, 200, 260, 48, white, 0.85, -2), CloudSpec(210, 160, 240, 44, white, 0.8, 3),
                         CloudSpec(-70, 380, 300, 54, white, 0.9, 2), CloudSpec(230, 430, 250, 48, white, 0.85, -3)]
    static let morning = [CloudSpec(170, 170, 270, 46, white, 0.7, -3), CloudSpec(-70, 350, 300, 52, white, 0.8, 2),
                          CloudSpec(230, 415, 240, 44, white, 0.75, -2)]
    static let sunrise = [CloudSpec(150, 300, 300, 52, (255, 205, 170), 0.55, -3), CloudSpec(-60, 420, 280, 46, (255, 225, 200), 0.6, 2),
                          CloudSpec(200, 120, 260, 40, (255, 200, 190), 0.35, 4)]
    static let golden = [CloudSpec(-70, 300, 300, 50, (255, 215, 170), 0.6, 3), CloudSpec(130, 150, 260, 40, (255, 225, 190), 0.45, -3),
                         CloudSpec(-50, 430, 260, 46, (255, 230, 190), 0.6, -2)]
    static let dusk = [CloudSpec(-60, 330, 300, 50, (255, 150, 150), 0.42, 3), CloudSpec(220, 250, 240, 42, (255, 170, 170), 0.36, -4),
                       CloudSpec(-40, 440, 260, 40, (255, 160, 130), 0.42, -2)]
    static let blueHour = [CloudSpec(-70, 330, 260, 46, (255, 170, 170), 0.38, -4), CloudSpec(230, 372, 240, 40, (255, 190, 180), 0.32, 3)]
    static let overcast = [CloudSpec(-90, -50, 420, 150, (44, 52, 66), 0.9, -2), CloudSpec(170, -40, 380, 140, (52, 60, 74), 0.85, 3),
                           CloudSpec(-70, 100, 380, 100, (66, 76, 92), 0.75, 2), CloudSpec(190, 120, 300, 90, (78, 88, 104), 0.7, -3),
                           CloudSpec(-60, 250, 360, 90, (150, 160, 174), 0.6, -2), CloudSpec(200, 290, 280, 80, (176, 184, 196), 0.55, 3),
                           CloudSpec(-40, 400, 360, 80, (196, 203, 212), 0.6, 1)]
    static let rain = [CloudSpec(-90, -60, 420, 170, (18, 26, 42), 0.9, -2), CloudSpec(160, -50, 400, 160, (24, 34, 54), 0.88, 3),
                       CloudSpec(-70, 100, 400, 110, (38, 50, 74), 0.75, 2), CloudSpec(180, 110, 300, 100, (46, 60, 86), 0.7, -3),
                       CloudSpec(-60, 250, 380, 90, (70, 86, 116), 0.55, -2)]
    static let storm = [CloudSpec(-80, -60, 440, 170, (10, 12, 30), 0.95, -2), CloudSpec(150, -50, 420, 170, (14, 16, 38), 0.95, 3),
                        CloudSpec(-60, 90, 400, 110, (28, 32, 70), 0.8, 2), CloudSpec(170, 90, 320, 100, (96, 108, 190), 0.55, -3),
                        CloudSpec(-60, 230, 380, 90, (40, 46, 92), 0.6, -2)]
    static let snow = [CloudSpec(-90, -40, 380, 150, (170, 184, 204), 0.7, -2), CloudSpec(150, -30, 380, 140, (182, 196, 216), 0.65, 3),
                       CloudSpec(-40, 120, 320, 80, (196, 208, 224), 0.55, -3), CloudSpec(190, 150, 260, 70, (206, 216, 230), 0.5, 2)]

    /// Partly cloudy: white clouds with a grey-blue underside, one of them just under the sun.
    static func partly(sun: (x: Double, y: Double)) -> [CloudSpec] {
        let tops = [(sun.x - 100, sun.y - 30, 260.0, 70.0, 0.95, -4.0), (-80, 170, 320, 80, 0.9, 2), (200, 110, 240, 64, 0.85, -2),
                    (-60, 360, 340, 80, 0.95, 3), (230, 400, 230, 60, 0.9, -3)]
        return tops.flatMap { c in
            [CloudSpec(c.0, c.1 + c.3 * 0.28, c.2, c.3, (120, 150, 190), c.4 * 0.55, c.5), CloudSpec(c.0, c.1, c.2, c.3, white, c.4, c.5)]
        }
    }
}

struct SkyPainter {
    let g: GraphicsContext
    let size: CGSize
    /// The blended look, for everything the weather doesn't change (colours, the sun, the stars).
    let look: SkyLook
    /// The weather's own looks while it changes, for clouds, rain and fog.
    let parts: [(look: SkyLook, weight: Double)]
    let sunDate: Date
    /// Seconds, for everything that moves.
    let t: Double
    let still: Bool
    let sill: (top: Double, front: Double)

    private var w: Double { size.width }
    private var h: Double { size.height }
    /// Points per point of the 402-wide page the mockup was drawn on.
    private var s: Double { size.width / 402 }
    private func X(_ x: Double) -> Double { x * w / 402 }
    private func Y(_ y: Double) -> Double { y * h / 874 }
    private var dayness: Double { Sky.smooth((look.sunElevation + 6) / 12) }

    // MARK: Layers

    func paintBack() {
        gradient()
        nightGlow()
        milkyWay()
        stars()
        cirrus()
        arc()
        body()
        horizon()
        plane()
        for part in parts {
            clouds(part.look, weight: part.weight)
            weatherGlow(part.look, weight: part.weight)
            fogBank(part.look, weight: part.weight, front: false)
        }
        birds()
        shootingStar()
        lightning()
    }

    func paintFall() {
        for part in parts {
            if part.look.rain > 0.01 {
                rain(part.look, weight: part.weight, count: part.look.lightning ? 120 : 150, seed: 7, length: 34...84,
                     width: 1...1.5, alpha: part.look.lightning ? 0.10...0.36 : 0.14...0.5, until: sill.front, speed: 1)
            }
            if part.look.snow > 0.01 {
                flakes(part.look, weight: part.weight, count: 90, seed: 3, radius: 0.8...2.75, alpha: 0.5...0.95, blurBig: true, speed: 1)
            }
        }
    }

    func paintFront() {
        for part in parts {
            if part.look.rain > 0.01 {
                rain(part.look, weight: part.weight, count: part.look.lightning ? 20 : 26, seed: 17, length: 26...60,
                     width: 1...1.4, alpha: 0.18...0.42, until: sill.top + (sill.front - sill.top) * 0.4, speed: 1.25)
                splashes(part.look, weight: part.weight, count: part.look.lightning ? 10 : 12)
            }
            if part.look.snow > 0.01 {
                flakes(part.look, weight: part.weight, count: 26, seed: 11, radius: 1.5...5, alpha: 0.35...0.8, blurBig: true, speed: 1.6,
                       soft: true)
            }
            fogBank(part.look, weight: part.weight, front: true)
        }
    }

    // MARK: The sky itself

    private func gradient() {
        let stops = look.gradient.enumerated().map { i, c in
            Gradient.Stop(color: c.color, location: Double(i) / Double(max(look.gradient.count - 1, 1)))
        }
        g.fill(Path(CGRect(origin: .zero, size: size)),
               with: .linearGradient(Gradient(stops: stops), startPoint: .zero, endPoint: CGPoint(x: 0, y: h)))
    }

    /// The faint band of the night sky, and the glow low over the sill on a clear night.
    private func nightGlow() {
        let night = 1 - dayness
        let clear = parts.reduce(0.0) { $0 + $1.weight * ($1.look.condition == .clear || $1.look.condition == .partlyCloudy ? 1 : 0) }
        guard night * clear > 0.02 else { return }
        let a = night * clear
        var band = g
        band.translateBy(x: X(201), y: Y(190))
        band.rotate(by: .degrees(-24))
        band.fill(Path(ellipseIn: CGRect(x: -X(320), y: -Y(150), width: X(640), height: Y(300))),
                  with: .radialGradient(Gradient(colors: [Color(red: 100 / 255, green: 120 / 255, blue: 1).opacity(0.16 * a), .clear]),
                                        center: .zero, startRadius: 0, endRadius: X(320) * 0.68))
        ellipseGlow(CGRect(x: X(-60), y: Y(380), width: X(520), height: Y(300)), color: Color(red: 100 / 255, green: 120 / 255, blue: 240 / 255),
                    alpha: 0.3 * a, bottom: true)
    }

    /// How clear the sky is, 0 to 1: clear and partly cloudy count.
    private var clearness: Double {
        parts.reduce(0.0) { $0 + $1.weight * ($1.look.condition == .clear ? 1 : $1.look.condition == .partlyCloudy ? 0.6 : 0) }
    }

    /// The Milky Way on a clear night: a soft band of thousands of faint stars with a dark lane of dust down its middle.
    private func milkyWay() {
        let a = look.stars * clearness * (1 - dayness)
        guard a > 0.03 else { return }
        var band = g
        band.translateBy(x: X(201), y: Y(200))
        band.rotate(by: .degrees(-32))
        // The glow: two long soft clouds of light, one bluish, one warm at the core.
        band.fill(Path(ellipseIn: CGRect(x: -X(420), y: -Y(70), width: X(840), height: Y(140))),
                  with: .radialGradient(Gradient(colors: [Color(red: 0.62, green: 0.68, blue: 1).opacity(0.13 * a), .clear]),
                                        center: .zero, startRadius: 0, endRadius: X(420)))
        band.fill(Path(ellipseIn: CGRect(x: -X(150), y: -Y(34), width: X(300), height: Y(68))),
                  with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.86, blue: 0.72).opacity(0.10 * a), .clear]),
                                        center: CGPoint(x: X(30), y: 0), startRadius: 0, endRadius: X(150)))
        // The star dust: many tiny points, thickest along the middle.
        var r = Seeded(77)
        for _ in 0..<520 {
            let along = r.range(-430, 430)
            let across = (r.next() + r.next() + r.next() - 1.5) * 34 * (1 - abs(along) / 700)
            let d = (0.35 + r.next() * 0.6) * s
            let o = (0.18 + r.next() * 0.5) * a
            band.fill(Path(ellipseIn: CGRect(x: X(along) - d / 2, y: Y(across) - d / 2, width: d, height: d)),
                      with: .color(Color(red: 0.86 + r.next() * 0.14, green: 0.88, blue: 1).opacity(o)))
        }
        // The dust lane: a darker ribbon that splits the band, as in a long-exposure photo.
        let top = look.gradient.first?.color ?? .black
        var lane = Path()
        lane.move(to: CGPoint(x: -X(420), y: Y(4)))
        lane.addCurve(to: CGPoint(x: X(420), y: -Y(2)), control1: CGPoint(x: -X(140), y: -Y(10)), control2: CGPoint(x: X(120), y: Y(14)))
        var soft = band
        soft.addFilter(.blur(radius: 6 * s))
        soft.stroke(lane, with: .color(top.opacity(0.55 * a)), style: StrokeStyle(lineWidth: 9 * s, lineCap: .round))
    }

    private func stars() {
        guard look.stars > 0.01 else { return }
        // Faint background stars, too small to twinkle, give the sky its depth.
        var dust = Seeded(5)
        for _ in 0..<260 {
            let x = dust.next() * w, y = pow(dust.next(), 1.25) * Y(480)
            let d = (0.45 + dust.next() * 0.55) * s
            g.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)),
                   with: .color(Color.white.opacity(look.stars * (0.12 + dust.next() * 0.3))))
        }
        var r = Seeded(21)
        for _ in 0..<150 {
            let x = r.next() * w
            let y = pow(r.next(), 1.4) * Y(470)
            let d = (0.8 + r.next() * 1.5) * s
            let o = 0.35 + r.next() * 0.65
            let glows = r.next() > 0.85
            let speed = r.range(0.4, 1.4), phase = r.range(0, 6.28)
            let twinkle = still ? 1 : 0.7 + 0.3 * sin(t * speed + phase)
            let a = look.stars * o * twinkle
            // Real stars have colour: a few warm, a few blue-white.
            let tint = r.next()
            let starColor = tint < 0.12 ? Color(red: 1, green: 0.84, blue: 0.68) : tint > 0.86 ? Color(red: 0.78, green: 0.86, blue: 1) : Color.white
            if glows {
                g.fill(Path(ellipseIn: CGRect(x: x - d * 2, y: y - d * 2, width: d * 4, height: d * 4)),
                       with: .radialGradient(Gradient(colors: [.white.opacity(0.5 * a), .clear]), center: CGPoint(x: x, y: y),
                                             startRadius: 0, endRadius: d * 2))
            }
            g.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(starColor.opacity(a)))
            // The brightest few get the little cross a camera sees.
            if glows && o > 0.8 {
                let k = d * 3.2
                var cross = Path()
                cross.move(to: CGPoint(x: x - k, y: y)); cross.addLine(to: CGPoint(x: x + k, y: y))
                cross.move(to: CGPoint(x: x, y: y - k)); cross.addLine(to: CGPoint(x: x, y: y + k))
                g.stroke(cross, with: .color(starColor.opacity(0.35 * a)), lineWidth: 0.5 * s)
            }
        }
    }

    /// High, thin streaks of ice cloud on a clear day, lit warm when the sun is low.
    private func cirrus() {
        let a = clearness * dayness * (1 - look.stars)
        guard a > 0.05 else { return }
        let low = 1 - Sky.smooth((look.sunElevation - 4) / 14)
        let tint = Color.white.mixed(with: Color(red: 1, green: 0.78, blue: 0.62), low * 0.8)
        var r = Seeded(41)
        let drift = still ? 0 : t * 0.6
        for i in 0..<4 {
            let cx = (r.range(-40, 440) + drift * (0.5 + Double(i) * 0.15)).truncatingRemainder(dividingBy: 520) - 60
            let cy = r.range(70, 250)
            var wisp = g
            wisp.translateBy(x: X(cx), y: Y(cy))
            wisp.rotate(by: .degrees(r.range(-14, -4)))
            wisp.addFilter(.blur(radius: 3.5 * s))
            for k in 0..<6 {
                let dy = Double(k) * 4.2 - 10
                let len = r.range(70, 150)
                var p = Path()
                p.move(to: CGPoint(x: -X(len / 2), y: Y(dy)))
                p.addQuadCurve(to: CGPoint(x: X(len / 2), y: Y(dy + r.range(-6, 6))), control: CGPoint(x: 0, y: Y(dy - r.range(2, 9))))
                wisp.stroke(p, with: .color(tint.opacity(r.range(0.10, 0.22) * a)),
                            style: StrokeStyle(lineWidth: r.range(1.5, 4) * s, lineCap: .round))
            }
        }
    }

    /// Far hills along the bottom of the sky, fading into the haze, with the lights of little towns on them after dark.
    /// They sit just behind the sill, so NOCTIS looks out over a landscape instead of into a flat colour.
    private func horizon() {
        let base = sill.top * h + 3
        let haze = look.gradient.last?.color ?? .gray
        let night = 1 - dayness
        let dark = Color(red: 0.03, green: 0.04, blue: 0.08).mixed(with: Color(red: 0.22, green: 0.30, blue: 0.42), dayness)
        let layers: [(lift: Double, amp: Double, mix: Double, seed: UInt64)] = [(30, 11, 0.22, 3), (20, 9, 0.42, 8), (10, 6, 0.66, 13)]
        for (n, layer) in layers.enumerated() {
            var r = Seeded(layer.seed)
            let waves = (0..<4).map { _ in (f: r.range(0.008, 0.03), p: r.range(0, 6.28), a: r.range(0.3, 1)) }
            func ridge(_ x: Double) -> Double {
                let y = waves.reduce(0.0) { $0 + sin(x / s * $1.f + $1.p) * $1.a } / 2.2
                return base - Y(layer.lift) - Y(layer.amp) * (0.5 + 0.5 * y)
            }
            var path = Path()
            path.move(to: CGPoint(x: 0, y: base + Y(20)))
            for x in stride(from: 0.0, through: w, by: 3 * s) { path.addLine(to: CGPoint(x: x, y: ridge(x))) }
            path.addLine(to: CGPoint(x: w, y: base + Y(20)))
            path.closeSubpath()
            let color = haze.mixed(with: dark, layer.mix * (0.55 + 0.45 * night))
            g.fill(path, with: .linearGradient(Gradient(colors: [color, color.mixed(with: haze, 0.25)]),
                                                startPoint: CGPoint(x: 0, y: base - Y(layer.lift + layer.amp)),
                                                endPoint: CGPoint(x: 0, y: base)))
            // A thin bright rim where the low sun catches the nearest ridge.
            if n == layers.count - 1, dayness > 0.05 {
                let rim = 1 - Sky.smooth((look.sunElevation - 2) / 16)
                if rim > 0.05 {
                    var top = Path()
                    top.move(to: CGPoint(x: 0, y: ridge(0)))
                    for x in stride(from: 0.0, through: w, by: 3 * s) { top.addLine(to: CGPoint(x: x, y: ridge(x))) }
                    g.stroke(top, with: .color(Color(red: 1, green: 0.8, blue: 0.6).opacity(0.25 * rim * dayness)), lineWidth: 0.8 * s)
                }
            }
            // Town lights on the two nearer ridges.
            guard n > 0, night > 0.2 else { continue }
            var lights = Seeded(layer.seed &+ 100)
            let towns = (0..<3).map { _ in lights.range(30, 380) }
            for town in towns {
                for _ in 0..<(n == 1 ? 14 : 22) {
                    let x = X(town + (lights.next() - 0.5) * (n == 1 ? 40 : 60))
                    let y = ridge(x) + lights.range(1.5, Y(layer.lift) + 2)
                    guard y < base else { continue }
                    let d = (n == 1 ? 0.9 : 1.3) * s * lights.range(0.7, 1.3)
                    let flicker = still ? 1 : 0.75 + 0.25 * sin(t * lights.range(0.5, 2) + lights.range(0, 6))
                    let warm = lights.next() < 0.8
                    let c = warm ? Color(red: 1, green: 0.78, blue: 0.48) : Color(red: 0.85, green: 0.92, blue: 1)
                    let a = (night - 0.2) / 0.8 * flicker * lights.range(0.5, 1)
                    g.fill(Path(ellipseIn: CGRect(x: x - d * 2, y: y - d * 2, width: d * 4, height: d * 4)),
                           with: .radialGradient(Gradient(colors: [c.opacity(0.35 * a), .clear]), center: CGPoint(x: x, y: y),
                                                 startRadius: 0, endRadius: d * 2))
                    g.fill(Path(ellipseIn: CGRect(x: x - d / 2, y: y - d / 2, width: d, height: d)), with: .color(c.opacity(a)))
                }
            }
        }
    }

    /// A plane crossing the night sky now and then: a steady white light and a red one that blinks.
    private func plane() {
        guard !still, look.stars > 0.3 else { return }
        let period = 95.0, crossing = 60.0
        let cycle = floor(t / period)
        let age = (t - cycle * period) / crossing
        guard age < 1 else { return }
        var r = Seeded(UInt64(cycle) &+ 31)
        let leftward = r.next() < 0.5
        let y0 = r.range(80, 260), y1 = y0 + r.range(-30, 30)
        let x = X(leftward ? 430 - age * 460 : -30 + age * 460)
        let y = Y(y0 + (y1 - y0) * age)
        let a = look.stars * Sky.smooth(min(age, 1 - age) * 12)
        g.fill(Path(ellipseIn: CGRect(x: x - 0.8 * s, y: y - 0.8 * s, width: 1.6 * s, height: 1.6 * s)), with: .color(.white.opacity(0.85 * a)))
        let blink = (t * 1.1).truncatingRemainder(dividingBy: 1) < 0.12
        if blink {
            let bx = x + (leftward ? 3 : -3) * s
            g.fill(Path(ellipseIn: CGRect(x: bx - 3 * s, y: y - 3 * s, width: 6 * s, height: 6 * s)),
                   with: .radialGradient(Gradient(colors: [Color(red: 1, green: 0.25, blue: 0.2).opacity(0.9 * a), .clear]),
                                         center: CGPoint(x: bx, y: y), startRadius: 0, endRadius: 3 * s))
        }
    }

    /// The dotted path the sun and moon walk: the mockup's dashes, 2 on and 7 off.
    private func arc() {
        var weight = 0.0
        for part in parts {
            let c: Double
            switch part.look.condition {
            case .clear: c = 1
            case .partlyCloudy: c = 1.05
            case .cloudy: c = 0.5
            case .fog: c = 1.1
            case .snow: c = 0.8
            case .rain: c = 0.45
            case .storm: c = 0.36
            }
            weight += part.weight * c
        }
        let alpha = (0.3 + 0.2 * dayness) * weight
        guard alpha > 0.02 else { return }
        let tint = Color(red: 190 / 255, green: 205 / 255, blue: 1).mixed(with: .white, dayness)
        var path = Path()
        path.move(to: CGPoint(x: X(-30), y: Y(456)))
        path.addCurve(to: CGPoint(x: X(201), y: Y(40)), control1: CGPoint(x: X(6), y: Y(190)), control2: CGPoint(x: X(112), y: Y(40)))
        path.addCurve(to: CGPoint(x: X(432), y: Y(456)), control1: CGPoint(x: X(290), y: Y(40)), control2: CGPoint(x: X(396), y: Y(190)))
        g.stroke(path, with: .color(tint.opacity(alpha)),
                 style: StrokeStyle(lineWidth: 1.4 * s, lineCap: .round, dash: [2 * s, 7 * s]))
    }

    // MARK: The sun and the moon

    private func body() {
        let p = SkyArc.point(look.arcProgress)
        let c = CGPoint(x: p.x * w, y: p.y * h)
        let clarity = look.bodyClarity
        if look.isDay {
            // Behind cloud the sun is only a brightness in the sky (the mockup's overcast and fog); in a clear sky a disc
            // with a wide bloom, and rays when it is low.
            let hidden = parts.reduce(0.0) { acc, part in
                let k: Double
                switch part.look.condition {
                case .cloudy: k = 0.55
                case .fog: k = 0.9
                case .snow: k = 0.3
                default: k = 0
                }
                return acc + part.weight * k
            }
            let low = 1 - Sky.smooth((look.sunElevation - 2) / 14)
            let core = SkyColor(0xFFFFF5).mixed(with: SkyColor(0xFFFAE1), low)
            let mid = SkyColor(0xFFFAD7).mixed(with: SkyColor(0xFFD796), low)
            let outer = SkyColor(0xFFF0BE).mixed(with: SkyColor(0xFF966E), low)
            let bloomD = (640 - 40 * (1 - low) + 60 * low) * s
            if clarity > 0.01 {
                bloom(at: c, diameter: bloomD, colors: [core.color.opacity(clarity), mid.color.opacity(0.55 * clarity + 0.13 * low * clarity),
                                                        outer.color.opacity(0.16 * clarity + 0.1 * low * clarity)])
                if low > 0.05 { rays(at: c, diameter: 900 * s, alpha: 0.55 * low * clarity) }
                sunDisc(at: c, diameter: (46 + 6 * low) * s, alpha: clarity, warm: low)
            }
            if hidden > 0.01 {
                let warm = parts.contains { $0.look.condition == .fog }
                bloom(at: c, diameter: 580 * s, colors: warm
                      ? [Color(red: 1, green: 238 / 255, blue: 200 / 255).opacity(0.9 * hidden), Color(red: 1, green: 225 / 255, blue: 170 / 255).opacity(0.5 * hidden),
                         Color(red: 1, green: 215 / 255, blue: 160 / 255).opacity(0.16 * hidden)]
                      : [Color.white.opacity(0.55 * hidden), Color.white.opacity(0.28 * hidden), Color.white.opacity(0.08 * hidden)])
            }
        } else if clarity > 0.01 {
            bloom(at: c, diameter: 420 * s, colors: [Color(red: 150 / 255, green: 170 / 255, blue: 1).opacity(0.24 * clarity),
                                                     Color(red: 120 / 255, green: 140 / 255, blue: 1).opacity(0.11 * clarity),
                                                     Color(red: 80 / 255, green: 100 / 255, blue: 220 / 255).opacity(0.05 * clarity)])
            moon(at: c, diameter: 50 * s, alpha: clarity)
        }
    }

    /// The mockup's bloom: a radial glow, full at the middle, 18% and 42% steps, gone at 70% of its radius.
    private func bloom(at c: CGPoint, diameter d: Double, colors: [Color]) {
        let r = d / 2
        g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: d, height: d)), with: .radialGradient(
            Gradient(stops: [.init(color: colors[0], location: 0), .init(color: colors[1], location: 0.18),
                             .init(color: colors[2], location: 0.42), .init(color: colors[2].opacity(0), location: 0.7)]),
            center: c, startRadius: 0, endRadius: r))
    }

    /// Thin rays round a low sun, fading out from it.
    private func rays(at c: CGPoint, diameter d: Double, alpha: Double) {
        let r = d / 2
        var path = Path()
        var a = 8.0
        while a < 368 {
            let a0 = a * .pi / 180, a1 = (a + 5) * .pi / 180
            path.move(to: c)
            path.addLine(to: CGPoint(x: c.x + cos(a0) * r, y: c.y + sin(a0) * r))
            path.addLine(to: CGPoint(x: c.x + cos(a1) * r, y: c.y + sin(a1) * r))
            path.closeSubpath()
            a += 14
        }
        let ray = Color(red: 1, green: 240 / 255, blue: 200 / 255)
        g.fill(path, with: .radialGradient(Gradient(stops: [.init(color: ray.opacity(0.6 * alpha), location: 0),
                                                           .init(color: ray.opacity(0), location: 0.66)]),
                                           center: c, startRadius: 0, endRadius: r))
    }

    private func sunDisc(at c: CGPoint, diameter d: Double, alpha: Double, warm: Double) {
        let r = d / 2
        let disc = SkyColor(0xFFF6DA).mixed(with: SkyColor(0xFFF0C8), warm).color
        softGlow(at: c, radius: r + 80 * s, color: Color(red: 1, green: 200 / 255, blue: 130 / 255), alpha: 0.6 * alpha)
        softGlow(at: c, radius: r + 30 * s, color: Color(red: 1, green: 235 / 255, blue: 190 / 255), alpha: 0.95 * alpha)
        g.fill(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: d, height: d)), with: .color(disc.opacity(alpha)))
    }

    /// The moon in tonight's real phase, painted like the mockup's: a pearly disc lit from the top left, three faint seas,
    /// a cool glow round it, and the dark part of the disc just visible.
    private func moon(at c: CGPoint, diameter d: Double, alpha: Double) {
        let r = d / 2
        softGlow(at: c, radius: r + 110 * s, color: Color(red: 140 / 255, green: 160 / 255, blue: 1), alpha: 0.3 * alpha)
        softGlow(at: c, radius: r + 36 * s, color: Color(red: 210 / 255, green: 220 / 255, blue: 1), alpha: 0.6 * alpha)
        let disc = Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: d, height: d))
        g.fill(disc, with: .color(Color(skyHex: 0xF2EEE7).opacity(0.1 * alpha)))

        let age = MoonPhase.age(at: sunDate)
        let waxing = age < 0.5
        let k = cos(2 * Double.pi * age)          // 1 new, -1 full
        let gibbous = k < 0
        let rx = r * abs(k)
        var lit = Path()
        let side: Double = waxing ? 1 : -1
        lit.move(to: CGPoint(x: c.x, y: c.y - r))
        lit.addArc(center: c, radius: r, startAngle: .degrees(-90), endAngle: .degrees(90), clockwise: !waxing)
        let tx = side * (gibbous ? -1 : 1)
        for i in 0...32 {
            let th = Double(i) / 32 * Double.pi
            lit.addLine(to: CGPoint(x: c.x + tx * rx * sin(th), y: c.y + r * cos(th)))
        }
        lit.closeSubpath()
        var face = g
        face.clip(to: lit)
        face.fill(disc, with: .radialGradient(
            Gradient(stops: [.init(color: .white.opacity(alpha), location: 0), .init(color: Color(skyHex: 0xEEEAE0).opacity(alpha), location: 0.55),
                             .init(color: Color(skyHex: 0xC9C5BA).opacity(alpha), location: 1)]),
            center: CGPoint(x: c.x - r + d * 0.34, y: c.y - r + d * 0.32), startRadius: 0, endRadius: d * 0.75))
        for (fx, fy, fd, fa) in [(0.52, 0.22, 0.2, 0.28), (0.24, 0.56, 0.16, 0.25), (0.6, 0.6, 0.12, 0.22)] {
            face.fill(Path(ellipseIn: CGRect(x: c.x - r + d * fx, y: c.y - r + d * fy, width: d * fd, height: d * fd)),
                      with: .color(Color(white: 150 / 255).opacity(fa * alpha)))
        }
    }

    private func softGlow(at c: CGPoint, radius: Double, color: Color, alpha: Double) {
        g.fill(Path(ellipseIn: CGRect(x: c.x - radius, y: c.y - radius, width: 2 * radius, height: 2 * radius)), with: .radialGradient(
            Gradient(stops: [.init(color: color.opacity(alpha), location: 0), .init(color: color.opacity(alpha * 0.35), location: 0.35),
                             .init(color: color.opacity(0), location: 1)]),
            center: c, startRadius: 0, endRadius: radius))
    }

    private func ellipseGlow(_ rect: CGRect, color: Color, alpha: Double, bottom: Bool) {
        let centre = CGPoint(x: rect.midX, y: bottom ? rect.maxY : rect.midY)
        g.fill(Path(ellipseIn: rect.insetBy(dx: -rect.width * 0.2, dy: -rect.height * 0.2)), with: .radialGradient(
            Gradient(stops: [.init(color: color.opacity(alpha), location: 0), .init(color: color.opacity(0), location: 0.7)]),
            center: centre, startRadius: 0, endRadius: max(rect.width, rect.height) * 0.7))
    }

    // MARK: Clouds

    /// The clouds for one look: the mockup's set for that weather (and, in a clear sky, for that time of day), drifting
    /// slowly to the right. Night darkens them into the sky.
    private func clouds(_ l: SkyLook, weight: Double) {
        guard weight > 0.01 else { return }
        let e = l.sunElevation
        let day = Sky.smooth((e + 6) / 12)
        let evening = l.phase == .golden || l.phase == .dusk || l.phase == .evening || l.phase == .afternoon ? 1.0 : 0.0
        func bump(_ c: Double, _ width: Double) -> Double { Sky.smooth(1 - abs(e - c) / width) }
        var sets: [([CloudSpec], Double)] = []
        switch l.condition {
        case .clear:
            sets = [(Clouds.sunrise, (1 - evening) * bump(2, 9)), (Clouds.morning, (1 - evening) * bump(17, 12)),
                    (Clouds.midday, Sky.smooth((e - 20) / 14)), (Clouds.golden, evening * bump(4, 10)),
                    (Clouds.dusk, evening * bump(-4, 5)), (Clouds.blueHour, (1 - evening) * bump(-7, 5))]
            let total = sets.reduce(0) { $0 + $1.1 }
            if total > 1 { sets = sets.map { ($0.0, $0.1 / total) } }
        case .partlyCloudy:
            let p = SkyArc.point(l.arcProgress)
            sets = [(Clouds.partly(sun: (p.x * 402, p.y * 874)), 1)]
        case .cloudy: sets = [(Clouds.overcast, 1)]
        case .rain: sets = [(Clouds.rain, 1)]
        case .storm: sets = [(Clouds.storm, 1)]
        case .snow: sets = [(Clouds.snow, 1)]
        case .fog: sets = []
        }
        // At night the weather's clouds sink into the dark sky; a clear night has none.
        let nightDim = l.condition == .clear ? 0 : 0.62 * (1 - day)
        let nightColor = l.gradient[1].mixed(with: SkyColor(0x0A0E1C), 0.4)
        for (specs, k) in sets where k > 0.01 {
            for (i, spec) in specs.enumerated() {
                let color = spec.color.mixed(with: nightColor, nightDim)
                cloud(spec, index: i, color: color, alpha: spec.alpha * k * weight)
            }
        }
    }

    /// One cloud: the mockup filled an ellipse and tore its edge with fractal noise, then blurred it. Here: a few dozen
    /// overlapping soft lumps, wider than tall, inside that ellipse, blurred together.
    private func cloud(_ spec: CloudSpec, index: Int, color: SkyColor, alpha: Double) {
        let drift = still ? 0 : t * (1.6 + Double(index % 3) * 0.9)
        let span = 402.0 + spec.w + 120
        let x0 = (spec.x + 60 + drift).truncatingRemainder(dividingBy: span) - 60
        let rect = CGRect(x: X(x0), y: Y(spec.y), width: spec.w * s, height: spec.h * s)
        g.drawLayer { layer in
            layer.opacity = alpha
            layer.addFilter(.blur(radius: (6 + spec.h * 0.04) * s))
            layer.translateBy(x: rect.midX, y: rect.midY)
            layer.rotate(by: .degrees(spec.tilt))
            let fill = GraphicsContext.Shading.color(color.color)
            var r = Seeded(UInt64(index) &* 31 &+ UInt64(spec.w) &+ 5)
            // The body: a slightly smaller ellipse, then lumps round its edge so the outline is broken and uneven.
            layer.fill(Path(ellipseIn: CGRect(x: -rect.width * 0.4, y: -rect.height * 0.34, width: rect.width * 0.8, height: rect.height * 0.68)),
                       with: fill)
            for _ in 0..<22 {
                let a = r.range(0, 2 * Double.pi)
                let reach = r.range(0.35, 0.95)
                let cx = cos(a) * rect.width * 0.42 * reach
                let cy = sin(a) * rect.height * 0.4 * reach
                let lw = rect.width * r.range(0.14, 0.34), lh = rect.height * r.range(0.3, 0.62)
                var lump = layer
                lump.opacity = r.range(0.45, 1)
                lump.fill(Path(ellipseIn: CGRect(x: cx - lw / 2, y: cy - lh / 2, width: lw, height: lh)), with: fill)
            }
        }
    }

    /// The soft light some weathers add: rain's pale glow over the sill, the storm's lit cloud on the right.
    private func weatherGlow(_ l: SkyLook, weight: Double) {
        switch l.condition {
        case .rain:
            ellipseGlow(CGRect(x: X(-60), y: Y(380), width: X(520), height: Y(200)), color: Color(red: 150 / 255, green: 180 / 255, blue: 230 / 255),
                        alpha: 0.3 * weight * (0.4 + 0.6 * Sky.smooth((l.sunElevation + 6) / 12)), bottom: true)
        case .storm:
            let c = CGPoint(x: X(-60) + X(560) * 0.86, y: Y(20) + Y(420) * 0.3)
            g.fill(Path(ellipseIn: CGRect(x: X(-60), y: Y(20), width: X(560), height: Y(420))), with: .radialGradient(
                Gradient(stops: [.init(color: Color(red: 190 / 255, green: 205 / 255, blue: 1).opacity(0.55 * weight), location: 0),
                                 .init(color: Color(red: 150 / 255, green: 165 / 255, blue: 1).opacity(0.22 * weight), location: 0.32),
                                 .init(color: .clear, location: 0.66)]),
                center: c, startRadius: 0, endRadius: X(560) * 0.9))
        default:
            break
        }
    }

    // MARK: Fog

    private func fogBank(_ l: SkyLook, weight: Double, front: Bool) {
        guard l.fog > 0.01, weight > 0.01 else { return }
        let day = Sky.smooth((l.sunElevation + 6) / 12)
        let color = SkyColor(0xFFFFFF).mixed(with: l.gradient[2].mixed(with: SkyColor(0x9AA0AA), 0.5), 1 - day).color
        let banks: [(Double, Double, Double, Double, Double, Double)] = front
            ? [(-120, 478, 560, 110, 0.55, 14), (40, 500, 480, 90, 0.4, 12)]
            : [(-140, 260, 520, 150, 0.7, 16), (120, 200, 520, 170, 0.62, 16), (-80, 340, 560, 140, 0.8, 16),
               (160, 120, 420, 110, 0.5, 16), (-100, 60, 480, 100, 0.4, 16)]
        for (i, b) in banks.enumerated() {
            let drift = still ? 0 : sin(t * 0.05 + Double(i)) * 24
            let rect = CGRect(x: X(b.0 + drift), y: Y(b.1), width: b.2 * s, height: b.3 * s)
            let a = b.4 * l.fog * weight
            g.drawLayer { layer in
                layer.addFilter(.blur(radius: b.5 * s))
                layer.fill(Path(ellipseIn: rect), with: .radialGradient(
                    Gradient(stops: [.init(color: color.opacity(a), location: 0), .init(color: color.opacity(a * 0.6), location: 0.4),
                                     .init(color: color.opacity(0), location: 0.72)]),
                    center: CGPoint(x: rect.midX, y: rect.midY), startRadius: 0, endRadius: max(rect.width, rect.height) / 2))
            }
        }
    }

    // MARK: Rain and snow

    /// The mockup's streaks: thin lines, clear at the top and brightest at the bottom, leaning 12 degrees, falling.
    private func rain(_ l: SkyLook, weight: Double, count: Int, seed: UInt64, length: ClosedRange<Double>, width: ClosedRange<Double>,
                      alpha: ClosedRange<Double>, until bottom: Double, speed: Double) {
        guard weight > 0.01 else { return }
        let rgb: (Double, Double, Double) = l.lightning ? (190, 205, 255) : (220, 235, 255)
        let color = Color(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255)
        let lean = tan(12 * Double.pi / 180)
        let floorY = bottom * h
        let n = Int(Double(count) * l.rain)
        var r = Seeded(seed)
        // Batched by brightness: four strengths, each streak in three steps from faint to full.
        var paths = Array(repeating: [Path(), Path(), Path()], count: 4)
        var widths = Array(repeating: 1.0, count: 4)
        for _ in 0..<n {
            let x0 = X(-40 + r.next() * 470)
            let y0 = r.next() * (floorY + 80 * s)
            let len = (length.lowerBound + r.next() * (length.upperBound - length.lowerBound)) * s
            let a = alpha.lowerBound + r.next() * (alpha.upperBound - alpha.lowerBound)
            let lw = (width.lowerBound + r.next() * (width.upperBound - width.lowerBound)) * s
            let v = r.range(760, 980) * s * speed
            let cycle = floorY + len + 40 * s
            let yTop = (y0 + (still ? 0 : t * v)).truncatingRemainder(dividingBy: cycle) - len - 20 * s
            let x = x0 - (yTop - y0) * lean
            let bucket = min(3, Int((a - alpha.lowerBound) / max(alpha.upperBound - alpha.lowerBound, 0.01) * 4))
            widths[bucket] = lw
            for step in 0..<3 {
                let f0 = Double(step) / 3, f1 = Double(step + 1) / 3
                var top = CGPoint(x: x - len * f0 * lean, y: yTop + len * f0)
                var end = CGPoint(x: x - len * f1 * lean, y: yTop + len * f1)
                guard top.y < floorY else { continue }
                if end.y > floorY { end = CGPoint(x: end.x, y: floorY) }
                if top.y < -len { top.y = -len }
                paths[bucket][step].move(to: top)
                paths[bucket][step].addLine(to: end)
            }
        }
        for bucket in 0..<4 {
            let a = (alpha.lowerBound + (Double(bucket) + 0.5) / 4 * (alpha.upperBound - alpha.lowerBound)) * weight
            for step in 0..<3 {
                g.stroke(paths[bucket][step], with: .color(color.opacity(a * [0.18, 0.55, 1][step])),
                         style: StrokeStyle(lineWidth: widths[bucket], lineCap: .round))
            }
        }
    }

    /// Rings where drops land on the sill, each living about two thirds of a second.
    private func splashes(_ l: SkyLook, weight: Double, count: Int) {
        guard weight > 0.01, l.rain > 0.01 else { return }
        let rgb: (Double, Double, Double) = l.lightning ? (190, 205, 255) : (255, 255, 255)
        let color = Color(red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255)
        let top = sill.top * h, front = sill.front * h
        for i in 0..<count {
            let life = 0.65
            let offset = Double(i) / Double(count) * life
            let cycle = still ? Double(i) : floor((t + offset) / life)
            let age = still ? 0.6 : ((t + offset) - cycle * life) / life
            var r = Seeded(UInt64(i) &* 977 &+ UInt64(max(0, cycle)))
            let x = r.next() * w
            let y = top + (front - top) * r.range(0.3, 0.95)
            let wd = (12 + r.next() * 22) * s * (0.4 + 0.6 * age)
            let a = (0.25 + r.next() * 0.45) * (1 - age) * weight
            let ring = CGRect(x: x - wd / 2, y: y - wd * 0.12, width: wd, height: wd * 0.24)
            g.stroke(Path(ellipseIn: ring), with: .color(color.opacity(a)), lineWidth: 1 * s)
            if age < 0.4 {
                g.fill(Path(roundedRect: CGRect(x: x - 0.75 * s, y: y - (6 + 8 * age) * s, width: 1.5 * s, height: 5 * s), cornerRadius: 1 * s),
                       with: .color(color.opacity(a)))
            }
        }
    }

    private func flakes(_ l: SkyLook, weight: Double, count: Int, seed: UInt64, radius: ClosedRange<Double>, alpha: ClosedRange<Double>,
                        blurBig: Bool, speed: Double, soft: Bool = false) {
        guard weight > 0.01 else { return }
        var r = Seeded(seed)
        let n = Int(Double(count) * l.snow)
        for _ in 0..<n {
            let x0 = r.next() * w
            let y0 = r.next() * (h + 20 * s)
            let rad = (radius.lowerBound + pow(r.next(), 1.6) * (radius.upperBound - radius.lowerBound)) * s
            let a = (alpha.lowerBound + r.next() * (alpha.upperBound - alpha.lowerBound)) * weight
            let v = r.range(22, 46) * s * speed
            let sway = r.range(8, 18) * s, swaySpeed = r.range(0.4, 0.9), phase = r.range(0, 6.28)
            let y = (y0 + (still ? 0 : t * v)).truncatingRemainder(dividingBy: h + 20 * s) - 10 * s
            let x = x0 + (still ? 0 : sway * sin(t * swaySpeed + phase))
            let c = CGPoint(x: x, y: y)
            // A faint halo, then the flake: big ones soft-edged, as if a little out of focus.
            g.fill(Path(ellipseIn: CGRect(x: x - rad * 2.5, y: y - rad * 2.5, width: rad * 5, height: rad * 5)), with: .radialGradient(
                Gradient(colors: [.white.opacity(0.35 * a), .clear]), center: c, startRadius: 0, endRadius: rad * 2.5))
            if soft || (blurBig && rad > 2 * s) {
                g.fill(Path(ellipseIn: CGRect(x: x - rad * 1.3, y: y - rad * 1.3, width: rad * 2.6, height: rad * 2.6)), with: .radialGradient(
                    Gradient(stops: [.init(color: .white.opacity(a), location: 0), .init(color: .white.opacity(a * 0.8), location: 0.55),
                                     .init(color: .white.opacity(0), location: 1)]), center: c, startRadius: 0, endRadius: rad * 1.3))
            } else {
                g.fill(Path(ellipseIn: CGRect(x: x - rad, y: y - rad, width: rad * 2, height: rad * 2)), with: .color(.white.opacity(a)))
            }
        }
    }

    // MARK: Small things

    /// Two or three birds crossing a clear morning sky.
    private func birds() {
        let clear = parts.reduce(0.0) { $0 + $1.weight * ($1.look.condition == .clear || $1.look.condition == .partlyCloudy ? 1 : 0) }
        let e = look.sunElevation
        let morning = look.phase == .morning || look.phase == .sunrise ? 1.0 : 0.0
        let a = clear * morning * Sky.smooth((e - 2) / 4) * (1 - Sky.smooth((e - 30) / 6))
        guard a > 0.02 else { return }
        let ink = look.phase == .sunrise ? Color(red: 90 / 255, green: 40 / 255, blue: 60 / 255) : Color(red: 20 / 255, green: 50 / 255, blue: 110 / 255)
        let loop = 70.0
        let p = still ? 0.5 : (t.truncatingRemainder(dividingBy: loop)) / loop
        for (bx, by, sc) in [(40.0, 176.0, 0.9), (70, 160, 0.6), (96, 186, 0.7)] {
            let x = X(-60 + (bx + p * 520).truncatingRemainder(dividingBy: 520))
            let y = Y(by) + (still ? 0 : sin(t * 0.8 + bx) * 3 * s)
            let flap = still ? 0 : sin(t * 6 + bx) * 0.25
            var path = Path()
            let k = 26 * sc * s / 26
            path.move(to: CGPoint(x: x + 1 * k, y: y + 8 * k))
            path.addQuadCurve(to: CGPoint(x: x + 13 * k, y: y + 6 * k), control: CGPoint(x: x + 7 * k, y: y + (0 + flap * 6) * k))
            path.addQuadCurve(to: CGPoint(x: x + 25 * k, y: y + 8 * k), control: CGPoint(x: x + 19 * k, y: y + (0 + flap * 6) * k))
            g.stroke(path, with: .color(ink.opacity(0.5 * a)), style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))
        }
    }

    /// Now and then on a clear night, a shooting star.
    private func shootingStar() {
        guard !still, look.stars > 0.3 else { return }
        let period = 23.0
        let cycle = floor(t / period)
        let age = (t - cycle * period) / 0.9
        guard age < 1 else { return }
        var r = Seeded(UInt64(cycle) &+ 7)
        let start = CGPoint(x: X(r.range(150, 380)), y: Y(r.range(90, 260)))
        let length = X(120)
        let angle = r.range(150, 165) * .pi / 180
        let head = CGPoint(x: start.x + cos(angle) * length * age, y: start.y + sin(angle) * length * age)
        let tail = CGPoint(x: head.x - cos(angle) * length * 0.6, y: head.y - sin(angle) * length * 0.6)
        var path = Path()
        path.move(to: tail)
        path.addLine(to: head)
        let a = look.stars * sin(age * Double.pi)
        g.stroke(path, with: .linearGradient(Gradient(colors: [.white.opacity(0), .white.opacity(0.95 * a)]), startPoint: tail, endPoint: head),
                 style: StrokeStyle(lineWidth: 1.6 * s, lineCap: .round))
    }

    /// A storm's flash every nine seconds or so, with the mockup's forked bolt on the right. Not drawn with Reduce Motion
    /// on, except the bolt the mockup shows, faintly.
    private func lightning() {
        let storm = parts.reduce(0.0) { $0 + $1.weight * ($1.look.lightning ? 1 : 0) }
        guard storm > 0.01 else { return }
        let flash: Double
        if still {
            flash = 0.8
        } else {
            let period = 9.0
            let phase = t - floor(t / period) * period
            switch phase {
            case 0..<0.09: flash = 1
            case 0.09..<0.16: flash = 0.25
            case 0.16..<0.24: flash = 0.8
            case 0.24..<0.6: flash = 0.8 * (1 - (phase - 0.24) / 0.36)
            default: flash = 0
            }
        }
        guard flash > 0 else { return }
        if !still {
            g.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(skyHex: 0xDDE4FF).opacity(0.16 * flash * storm)))
        }
        let pts: [(Double, Double)] = [(0, 0), (-14, 50), (2, 52), (-18, 112), (10, 62), (-5, 60)]
        var bolt = Path()
        for (i, p) in pts.enumerated() {
            let q = CGPoint(x: X(352 + p.0 * 1.4), y: Y(138 + p.1 * 1.4))
            if i == 0 { bolt.move(to: q) } else { bolt.addLine(to: q) }
        }
        var glow = g
        glow.addFilter(.blur(radius: 5 * s))
        glow.stroke(bolt, with: .color(Color(red: 170 / 255, green: 190 / 255, blue: 1).opacity(0.85 * flash * storm)),
                    style: StrokeStyle(lineWidth: 8 * s, lineCap: .round, lineJoin: .round))
        g.stroke(bolt, with: .color(Color(skyHex: 0xF2F6FF).opacity(flash * storm)),
                 style: StrokeStyle(lineWidth: 2.2 * s, lineCap: .round, lineJoin: .round))
    }
}

extension Color {
    func mixed(with other: Color, _ t: Double) -> Color {
        let a = UIColor(self), b = UIColor(other)
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0, r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let k = CGFloat(min(max(t, 0), 1))
        return Color(red: Double(r1 + (r2 - r1) * k), green: Double(g1 + (g2 - g1) * k), blue: Double(b1 + (b2 - b1) * k))
    }
}
