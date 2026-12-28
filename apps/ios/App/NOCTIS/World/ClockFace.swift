import UIKit

/// The big time: one on every page, geared like a real one. The minutes push the tens, the tens push the hour, and each figure
/// rolls over like a drum. It stands between the sky and the mountains, so a peak can pass in front of it.
final class ClockFace: UIView {
    private final class Reel: UIView {
        let a = UILabel(), b = UILabel()
        private let fade = CAGradientLayer()

        init(_ font: UIFont) {
            super.init(frame: .zero)
            for label in [a, b] {
                label.font = font
                label.textColor = .white
                label.textAlignment = .center
                addSubview(label)
            }
            fade.colors = [UIColor.clear.cgColor, UIColor.black.cgColor, UIColor.black.cgColor, UIColor.clear.cgColor]
            fade.locations = [0.02, 0.2, 0.82, 0.98]
            layer.mask = fade
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        func place(_ rect: CGRect) {
            guard frame != rect else { return }
            frame = rect
            fade.frame = bounds
            for label in [a, b] {
                label.bounds = CGRect(x: 0, y: 0, width: bounds.width + 20, height: bounds.height)
                label.center = CGPoint(x: bounds.midX, y: bounds.midY)
            }
        }

        /// - Returns: the figure mostly in sight.
        @discardableResult
        func set(_ v: Double, _ words: (Int) -> String) -> String {
            let i = Int(floor(v + 1e-6)), f = clamp(v - Double(i), 0, 1), x = words(i), y = words(i + 1)
            if a.text != x { a.text = x }
            if b.text != y { b.text = y }
            a.layer.transform = Self.roll(-f, bounds.height)
            b.layer.transform = Self.roll(1 - f, bounds.height)
            a.alpha = 1 - f * 1.05
            b.alpha = f * 1.05 - 0.05
            return f > 0.5 ? y : x
        }

        private static func roll(_ by: Double, _ height: CGFloat) -> CATransform3D {
            guard by != 0 else { return CATransform3DIdentity }
            var t = CATransform3DIdentity
            t.m34 = -1 / 600
            t = CATransform3DTranslate(t, 0, CGFloat(by) * height * 0.92, 0)
            return CATransform3DRotate(t, CGFloat(-by * 58 * .pi / 180), 1, 0, 0)
        }
    }

    private let size: CGFloat = 104
    private let hours, tens, ones: Reel
    private let colon = UILabel(), h = UILabel(), end = UILabel()
    private let digit: CGFloat
    private var hourWidth: CGFloat = 0
    private var length = 0.0

    /// Whether this phone writes times with AM and PM.
    static var twelve: Bool {
        !(DateFormatter.dateFormat(fromTemplate: "j", options: 0, locale: .current) ?? "h a").contains("H")
    }

    init() {
        let font = UIFont.monospacedDigitSystemFont(ofSize: size, weight: .thin)
        digit = ceil(("0" as NSString).size(withAttributes: [.font: font]).width)
        hours = Reel(font)
        tens = Reel(font)
        ones = Reel(font)
        super.init(frame: CGRect(x: 0, y: 0, width: 402, height: 124))
        colon.font = font
        colon.text = ":"
        h.font = .systemFont(ofSize: 32, weight: .regular)
        h.text = "h"
        end.font = .systemFont(ofSize: 21, weight: .medium)
        for label in [colon, h, end] {
            label.textColor = .white
            label.textAlignment = .center
            addSubview(label)
        }
        for reel in [hours, tens, ones] { addSubview(reel) }
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        layer.shadowColor = UIColor.white.cgColor
        layer.shadowOpacity = 0
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    /// Shows the world's clock as it is this moment.
    func paint(_ world: World, scale: CGFloat, dt: Double) {
        let seen = clamp(world.clockSeen.value, 0, 1) * clamp(1 - world.scroll / 150, 0, 1) * clamp(world.faint.value, 0, 1)
        alpha = seen
        isHidden = seen < 0.01
        guard !isHidden else { return }
        let s = CGFloat(world.clockSize.value) * scale
        transform = CGAffineTransform(scaleX: s, y: s)
        center = CGPoint(x: (201 - world.swayX.value * 46) * scale, y: (world.clockY.value * world.fit - world.scroll) * scale)

        let isLength = world.showsLength, twelve = Self.twelve
        length += ((isLength ? 1 : 0) - length) * (world.still ? 1 : 1 - exp(-dt * 12))
        let c = world.clock, whole = isLength ? 60000.0 : 1440.0
        var v = c.value.truncatingRemainder(dividingBy: whole)
        if v < 0 { v += whole }
        if abs(c.velocity) < 0.4, abs(c.value - c.value.rounded()) < 0.03 { v = v.rounded() }
        if v >= whole { v -= whole }
        let o = v.truncatingRemainder(dividingBy: 10), m = v.truncatingRemainder(dividingBy: 60)
        let hour = floor(v / 60) + max(0, m - 59)
        func write(_ x: Int) -> String {
            if isLength { return String(x) }
            return twelve ? String(x % 12 == 0 ? 12 : x % 12) : String(x % 24)
        }
        let shown = hours.set(hour, write)
        tens.set(floor(m / 10) + max(0, o - 9)) { String($0 % 6) }
        ones.set(o) { String($0 % 10) }

        let wide = digit * CGFloat(shown.count)
        hourWidth = hourWidth == 0 || world.still ? wide : hourWidth + (wide - hourWidth) * CGFloat(1 - exp(-dt * 16))
        let l = CGFloat(length), gap = digit * 0.42 * (1 - l) + 34 * l, tail = 30 * l
        // A length with no spare minutes reads "7 h", as it does everywhere else.
        let bare = isLength && Int(v.rounded()) % 60 == 0
        var x = bare ? (402 - hourWidth - 30) / 2 : (402 - hourWidth - gap - digit * 2 - tail) / 2
        hours.place(CGRect(x: x, y: 0, width: hourWidth, height: 124))
        x += hourWidth
        colon.frame = CGRect(x: x + digit * 0.21 - 30, y: -8, width: 60, height: 124)
        colon.alpha = (1 - l) * (world.clockHeld ? 0.5 : 1)
        h.frame = CGRect(x: x + 1, y: 62, width: 22, height: 40)
        h.alpha = l * 0.75
        x += gap
        tens.place(CGRect(x: x, y: 0, width: digit, height: 124))
        ones.place(CGRect(x: x + digit, y: 0, width: digit, height: 124))
        x += digit * 2
        let half = Int(v / 60) % 24 < 12 ? Calendar.current.amSymbol : Calendar.current.pmSymbol
        let words = isLength ? "m" : twelve ? half : ""
        if end.text != words {
            end.text = words
            end.font = isLength ? h.font : .systemFont(ofSize: 21, weight: .medium)
            end.sizeToFit()
        }
        end.alpha = bare ? 0 : 0.75
        tens.alpha = bare ? 0 : 1
        ones.alpha = bare ? 0 : 1
        end.center = CGPoint(x: x + (isLength ? 3 : 8) + end.bounds.width / 2, y: isLength ? 82 : 86)
    }
}
