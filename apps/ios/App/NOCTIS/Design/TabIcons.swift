import SwiftUI
import UIKit

/// The three pictures in the tab bar. Choosing one plays it: the moon swings and its star lights, the middle peak comes up in first
/// light, NOCTIS opens its eyes and looks round. One part of each is amber while its page is open; leaving lets the light go out.
@MainActor
enum TabIcon: Int, CaseIterable {
    case tonight, sleep, noctis

    static let size = CGSize(width: 30, height: 28)
    static let amber = UIColor(red: 1, green: 0.702, blue: 0.42, alpha: 1)

    /// The moments of a picture: `play` runs from 0 to 1 as it arrives, `lit` is how much of the amber is there.
    struct Moment: Equatable {
        var play = 1.0
        var lit = 0.0
    }

    /// The picture at rest, for the page that is open or not.
    static func resting(_ icon: TabIcon, open: Bool) -> UIImage { draw(icon, Moment(play: 1, lit: open ? 1 : 0), white: open) }

    static func draw(_ icon: TabIcon, _ m: Moment, white: Bool) -> UIImage {
        let main = white ? UIColor.white : UIColor(white: 1, alpha: 0.62)
        let format = UIGraphicsImageRendererFormat.preferred()
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { context in
            let g = context.cgContext
            // The drawings are on a square of 24.
            g.translateBy(x: 2, y: 1)
            g.scaleBy(x: 26 / 24, y: 26 / 24)
            switch icon {
            case .tonight: moon(g, m, main)
            case .sleep: peaks(g, m, main)
            case .noctis: device(g, m, main)
            }
        }.withRenderingMode(.alwaysOriginal)
    }

    private static func tone(_ main: UIColor, _ lit: Double) -> UIColor {
        var a: (CGFloat, CGFloat, CGFloat, CGFloat) = (0, 0, 0, 0), b = a
        main.getRed(&a.0, green: &a.1, blue: &a.2, alpha: &a.3)
        amber.getRed(&b.0, green: &b.1, blue: &b.2, alpha: &b.3)
        let t = CGFloat(clamp(lit, 0, 1))
        return UIColor(red: a.0 + (b.0 - a.0) * t, green: a.1 + (b.1 - a.1) * t, blue: a.2 + (b.2 - a.2) * t, alpha: a.3 + (b.3 - a.3) * t)
    }

    /// Runs past the end and comes back, like something with a little weight.
    private static func overshoot(_ t: Double) -> Double {
        t >= 1 ? 1 : 1 - exp(-6.2 * t) * cos(t * 9.5)
    }

    private static func moon(_ g: CGContext, _ m: Moment, _ main: UIColor) {
        let swing = CGFloat((1 - overshoot(m.play)) * -0.62)
        g.saveGState()
        g.translateBy(x: 11.5, y: 12.5)
        g.rotate(by: swing)
        let r: CGFloat = 9.2
        let disc = CGMutablePath()
        disc.addEllipse(in: CGRect(x: -r, y: -r, width: r * 2, height: r * 2))
        let bite = CGPath(ellipseIn: CGRect(x: -r + 7.2, y: -r - 4.4, width: r * 1.9, height: r * 1.9), transform: nil)
        g.addPath(disc.subtracting(bite))
        g.setFillColor(main.cgColor)
        g.fillPath()
        g.restoreGState()
        // The star, small and grey at rest, larger and amber when the page is open.
        let k = CGFloat(0.62 + 0.38 * clamp(m.lit, 0, 1) * overshoot(m.play)) * 4.4
        g.saveGState()
        g.translateBy(x: 17.8, y: 6.6)
        g.rotate(by: CGFloat((1 - m.play) * 1.5))
        let star = CGMutablePath()
        for i in 0..<4 {
            let a = CGFloat(i) * .pi / 2, tip = CGPoint(x: sin(a) * k, y: -cos(a) * k), b = a + .pi / 2
            if i == 0 { star.move(to: tip) }
            star.addQuadCurve(to: CGPoint(x: sin(b) * k, y: -cos(b) * k), control: CGPoint(x: sin(a + .pi / 4) * k * 0.2, y: -cos(a + .pi / 4) * k * 0.2))
        }
        star.closeSubpath()
        g.addPath(star)
        g.setFillColor(tone(main, m.lit).cgColor)
        g.fillPath()
        g.restoreGState()
    }

    private static func peak(_ x: CGFloat, _ top: CGFloat, _ half: CGFloat) -> CGPath {
        let base: CGFloat = 20.5, p = CGMutablePath()
        p.move(to: CGPoint(x: x - half, y: base))
        p.addArc(tangent1End: CGPoint(x: x, y: top), tangent2End: CGPoint(x: x + half, y: base), radius: 1.5)
        p.addArc(tangent1End: CGPoint(x: x + half, y: base), tangent2End: CGPoint(x: x, y: base), radius: 1.3)
        p.addArc(tangent1End: CGPoint(x: x - half, y: base), tangent2End: CGPoint(x: x, y: top), radius: 1.3)
        p.closeSubpath()
        return p
    }

    private static func peaks(_ g: CGContext, _ m: Moment, _ main: UIColor) {
        let up = overshoot(m.play), side = overshoot(clamp(m.play * 1.25, 0, 1))
        g.saveGState()
        g.clip(to: CGRect(x: -2, y: -2, width: 28, height: 22.5))
        for (x, top, half) in [(6.4, 11.6, 5.8), (18.2, 10.2, 5.4)] as [(CGFloat, CGFloat, CGFloat)] {
            g.addPath(peak(x, top + CGFloat(1 - side) * 1.6, half))
        }
        g.setFillColor(main.cgColor)
        g.fillPath()
        // The middle one stands in front, with a thin gap round it.
        let middle = peak(12, 3.4 + CGFloat(1 - up) * 13, 6.6)
        g.setBlendMode(.clear)
        g.addPath(middle)
        g.setLineWidth(2.4)
        g.setLineJoin(.round)
        g.drawPath(using: .fillStroke)
        g.setBlendMode(.normal)
        g.addPath(middle)
        g.setFillColor(tone(main, m.lit).cgColor)
        g.fillPath()
        g.restoreGState()
    }

    private static func device(_ g: CGContext, _ m: Moment, _ main: UIColor) {
        let hop = CGFloat(sin(clamp(m.play * 1.7, 0, 1) * .pi)) * -1.6
        g.translateBy(x: 0, y: m.play < 1 ? hop : 0)
        g.addPath(CGPath(roundedRect: CGRect(x: 2.6, y: 3, width: 18.8, height: 18.4), cornerWidth: 5.2, cornerHeight: 5.2, transform: nil))
        g.setFillColor(main.cgColor)
        g.fillPath()
        // Shut, open, a look to each side, and a blink.
        let p = m.play
        let open = p >= 1 ? 1 : smooth(0, 0.18, p) * (1 - 0.92 * exp(-pow((p - 0.84) / 0.05, 2)))
        let look = p >= 1 ? 0 : 1.7 * sin(smooth(0.18, 0.78, p) * 2 * .pi)
        for x in [8.9, 15.1] {
            let h = CGFloat(max(0.12, open)) * 6.6
            let eye = CGPath(roundedRect: CGRect(x: CGFloat(x + look) - 1.45, y: 12.2 - h / 2, width: 2.9, height: h),
                             cornerWidth: min(1.45, h / 2), cornerHeight: min(1.45, h / 2), transform: nil)
            g.setBlendMode(.clear)
            g.addPath(eye)
            g.fillPath()
            g.setBlendMode(.normal)
            if m.lit > 0.01 {
                g.addPath(eye)
                g.setFillColor(UIColor(red: 0.86, green: 0.46, blue: 0.1, alpha: CGFloat(clamp(m.lit, 0, 1))).cgColor)
                g.fillPath()
            }
        }
    }
}

/// Plays the pictures in the system's own tab bar. It looks the bar up and hands it one drawing after another; when there is no
/// bar to be found, the resting pictures the bar already has are what shows.
struct TabIconPlayer: UIViewRepresentable {
    let open: Int
    let still: Bool

    func makeUIView(context: Context) -> Player { Player() }
    func updateUIView(_ view: Player, context: Context) { view.show(open, still: still) }

    final class Player: UIView {
        private var open = -1, before = -1
        private var changed = 0.0
        private var link: CADisplayLink?
        private weak var bar: UITabBar?

        private func find() -> [UITabBarItem]? {
            if bar?.window == nil {
                func look(_ view: UIView) -> UITabBar? {
                    if let bar = view as? UITabBar { return bar }
                    for child in view.subviews { if let bar = look(child) { return bar } }
                    return nil
                }
                bar = window.flatMap(look)
            }
            guard let items = bar?.items, items.count == TabIcon.allCases.count else { return nil }
            return items
        }

        /// The open page's picture at rest; every other one waits at the first moment of its own play, so nothing flashes.
        private func rest(tries: Int = 8) {
            guard let items = find() else {
                if tries > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.rest(tries: tries - 1) } }
                return
            }
            UIView.performWithoutAnimation {
                for icon in TabIcon.allCases {
                    let i = icon.rawValue
                    items[i].image = TabIcon.resting(icon, open: false)
                    items[i].selectedImage = i == open ? TabIcon.resting(icon, open: true) : TabIcon.draw(icon, .init(play: 0, lit: 0), white: true)
                }
            }
        }

        func show(_ next: Int, still: Bool) {
            guard next != open else { return }
            before = open
            open = next
            changed = CACurrentMediaTime()
            stop()
            guard before >= 0, !still else {
                DispatchQueue.main.async { [weak self] in self?.rest() }
                return
            }
            let made = CADisplayLink(target: self, selector: #selector(tick))
            made.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
            made.add(to: .main, forMode: .common)
            link = made
        }

        private func stop() {
            link?.invalidate()
            link = nil
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window == nil { stop() } else if open >= 0 { DispatchQueue.main.async { [weak self] in self?.rest() } }
        }

        @objc private func tick() {
            guard let items = find() else { stop(); return }
            let t = CACurrentMediaTime() - changed
            // The bar's own glass slides over first; the picture plays as it lands.
            let play = clamp((t - 0.2) / 0.72, 0, 1), left = clamp(1 - t / 0.26, 0, 1)
            UIView.performWithoutAnimation {
                if let icon = TabIcon(rawValue: open) {
                    items[open].selectedImage = TabIcon.draw(icon, .init(play: play, lit: smooth(0, 0.35, play)), white: true)
                }
                if let icon = TabIcon(rawValue: before), left > 0 {
                    items[before].image = TabIcon.draw(icon, .init(play: 1, lit: left), white: false)
                }
            }
            if play >= 1 {
                stop()
                rest(tries: 0)
                Haptics.tick()
            }
        }
    }
}
