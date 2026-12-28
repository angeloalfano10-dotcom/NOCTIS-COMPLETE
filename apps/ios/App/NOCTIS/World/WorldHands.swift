import SwiftUI
import UIKit
import UIKit.UIGestureRecognizerSubclass
import NoctisCore

/// The design is drawn on a page 402 points wide and 874 tall. This puts a place on it onto this phone's screen, the same way the
/// world does, so words always stand where the picture leaves room for them.
@MainActor
enum Design {
    static let screen = UIScreen.main.bounds.size
    static let scale = screen.width / 402
    static let fit = min(1, screen.height / screen.width * 402 / 874)

    /// How far down the screen a place on the design is.
    static func y(_ v: Double) -> CGFloat { CGFloat(v) * fit * scale }
}

/// A drag that gives up as soon as the finger goes up or down, a few points in, so the page's own scroll takes the finger at once.
/// (Deciding only when the drag was recognised, ten points in, left a swipe that began on NOCTIS without scrolling the page.)
private final class DeviceSidePan: UIPanGestureRecognizer {
    private var start = CGPoint.zero

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        start = touches.first?.location(in: nil) ?? .zero
        super.touchesBegan(touches, with: event)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        if state == .possible, let now = touches.first?.location(in: nil) {
            let dx = abs(now.x - start.x), dy = abs(now.y - start.y)
            if max(dx, dy) > 3, dy >= dx {
                state = .failed
                return
            }
        }
        super.touchesMoved(touches, with: event)
    }
}

// MARK: - NOCTIS and the water

/// Where a finger finds NOCTIS and the lake. A sideways drag turns NOCTIS, a tap makes it laugh, a touch on the water leaves rings.
/// A finger that goes up or down is left to the page, which scrolls as usual.
struct NoctisTouch: UIViewRepresentable {
    /// Called for a tap: true when it landed on NOCTIS.
    var tapped: (Bool) -> Void = { _ in }

    func makeUIView(context: Context) -> Pad { Pad() }

    func updateUIView(_ view: Pad, context: Context) { view.tapped = tapped }

    final class Pad: UIView, UIGestureRecognizerDelegate {
        var tapped: (Bool) -> Void = { _ in }
        private var last = 0.0, wet = false, lastDrop = 0.0, lastX = 0.0
        private var world: World { .shared }

        init() {
            super.init(frame: .zero)
            backgroundColor = .clear
            let pan = DeviceSidePan(target: self, action: #selector(pan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap(_:))))
            isAccessibilityElement = true
            accessibilityLabel = "NOCTIS bedside clock"
            accessibilityHint = "Double tap to make it laugh"
            accessibilityTraits = .button
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        /// A place on the design's page.
        private func place(_ recognizer: UIGestureRecognizer) -> (x: Double, y: Double) { place(recognizer.location(in: nil)) }
        private func place(_ p: CGPoint) -> (x: Double, y: Double) {
            let s = Double((window?.bounds.width ?? 402) / 402)
            return (Double(p.x) / s, Double(p.y) / s)
        }

        // The eyes go to the finger at once, before anyone knows what it will do.
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            super.touchesBegan(touches, with: event)
            guard let touch = touches.first else { return }
            let p = place(touch.location(in: nil)), spot = world.spot(x: p.x, y: p.y)
            world.face.look(spot.x * 0.8, spot.y * 0.8, for: 0.9)
            world.stir()
        }

        @objc private func pan(_ pan: UIPanGestureRecognizer) {
            let p = place(pan), now = CACurrentMediaTime()
            switch pan.state {
            case .began:
                wet = !world.spot(x: p.x, y: p.y).on
                last = now
                lastX = p.x
                if wet { rings(p, 0.7) } else {
                    world.hold()
                    Haptics.selection()
                }
            case .changed:
                if wet {
                    if now - lastDrop > 0.055 { rings(p, 0.45) }
                } else {
                    if world.turn(by: p.x - lastX, dt: now - last) { Haptics.tick() }
                    world.face.look((p.x - 201) / 160, 0, for: 0.4)
                    lastX = p.x
                    last = now
                }
            case .ended, .cancelled, .failed:
                if !wet { world.letGo(stopped: now - last > 0.09) }
            default: break
            }
        }

        private func rings(_ p: (x: Double, y: Double), _ strength: Double) {
            lastDrop = CACurrentMediaTime()
            guard let spot = world.camera.lake(x: p.x, y: p.y) else { return }
            world.drop(spot.x, spot.z, strength)
            Haptics.room(strength * 0.3)
        }

        @objc private func tap(_ tap: UITapGestureRecognizer) {
            let p = place(tap), on = world.spot(x: p.x, y: p.y).on
            if on { Haptics.poke(world.poke()) } else {
                rings(p, 1)
                world.face.look((p.x - 201) / 160, -0.5, for: 1.2)
            }
            tapped(on)
        }

        override func accessibilityActivate() -> Bool {
            Haptics.poke(world.poke())
            return true
        }
    }
}

// MARK: - The big time, pulled

/// Lies over the big time. Pulled up or down it turns the time; a tap opens it.
struct TimeHandle: View {
    let grab: TimeGrab
    /// The time shown, in minutes after midnight.
    let minutes: Int
    var label = "Wake time"
    var tapHint = ""
    let choose: (Int) -> Void
    var tap: () -> Void = {}

    static let height: CGFloat = 122

    var body: some View {
        ZStack {
            // Only as wide as the figures: a pull-down at the side of the page refreshes it and leaves the time alone.
            HandlePad(grab: grab, minutes: minutes, choose: choose, tap: tap)
                .frame(width: 280 * Design.scale)
            VStack(spacing: 8) {
                arrow("chevron.up", by: 5).offset(y: grab.minutes == nil ? 0 : -6)
                arrow("chevron.down", by: -5).offset(y: grab.minutes == nil ? 0 : 6)
            }
            .padding(.trailing, 6)
            .frame(maxWidth: .infinity, alignment: .trailing)
            .animation(Pace.touch, value: grab.minutes == nil)
        }
        .frame(height: Self.height * Design.scale)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label)
        .accessibilityValue(AlarmFace.clock(minutes: grab.minutes ?? minutes))
        .accessibilityHint(tapHint)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { tap() }
        .accessibilityAdjustableAction { way in step(way == .increment ? 5 : -5) }
    }

    private func arrow(_ symbol: String, by change: Int) -> some View {
        Button { step(change) } label: {
            Image(systemName: symbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.white.opacity(0.9))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle(scale: 0.86, haptic: false))
    }

    /// Five minutes on or back.
    private func step(_ change: Int) {
        Haptics.tick()
        choose((minutes + change + 1440) % 1440)
    }
}

private struct HandlePad: UIViewRepresentable {
    let grab: TimeGrab
    let minutes: Int
    let choose: (Int) -> Void
    let tap: () -> Void

    func makeUIView(context: Context) -> Pad { Pad() }

    func updateUIView(_ view: Pad, context: Context) {
        view.grab = grab
        view.minutes = minutes
        view.tapped = tap
        view.isUserInteractionEnabled = context.environment.isEnabled
        grab.chose = choose
    }

    final class Pad: UIView, UIGestureRecognizerDelegate {
        var grab: TimeGrab?
        var minutes = 0
        var tapped: () -> Void = {}
        private var lastY: CGFloat = 0

        init() {
            super.init(frame: .zero)
            backgroundColor = .clear
            let pan = UIPanGestureRecognizer(target: self, action: #selector(pan(_:)))
            pan.delegate = self
            pan.maximumNumberOfTouches = 1
            addGestureRecognizer(pan)
            addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tap)))
        }

        required init?(coder: NSCoder) { fatalError("Made in code") }

        override func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: self)
            return abs(v.y) >= abs(v.x)
        }

        // The page would like this finger too: the time comes first.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            recognizer is UIPanGestureRecognizer && other is UIPanGestureRecognizer && other.view is UIScrollView
        }

        @objc private func pan(_ pan: UIPanGestureRecognizer) {
            let y = pan.location(in: nil).y
            switch pan.state {
            case .began:
                lastY = y
                grab?.begin(at: grab?.minutes ?? minutes)
            case .changed:
                grab?.drag(by: Double((y - lastY) / Design.scale))
                lastY = y
            case .ended, .cancelled, .failed:
                grab?.letGo()
            default: break
            }
        }

        @objc private func tap() {
            Haptics.tap()
            tapped()
        }
    }
}

// MARK: - The page and the world

private struct FollowsScroll: ViewModifier {
    let active: Bool
    @State private var top: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .background(alignment: .top) {
                Color.clear.frame(height: 1)
                    .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { y in
                        top = y
                        tell()
                    }
            }
            .onChange(of: active) { _, _ in tell() }
    }

    private func tell() {
        guard active else { return }
        World.shared.scrolled(to: -Double(top / Design.scale))
        World.shared.stir(0.4)
    }
}

/// Words over a page fade away while something else takes the scene.
private struct VeiledKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var veiled: Bool {
        get { self[VeiledKey.self] }
        set { self[VeiledKey.self] = newValue }
    }
}

private struct Veil: ViewModifier {
    @Environment(\.veiled) private var veiled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .opacity(veiled ? 0 : 1)
            .blur(radius: veiled && !reduceMotion ? 9 : 0)
            .animation(.easeOut(duration: veiled ? 0.24 : 0.5), value: veiled)
            .allowsHitTesting(!veiled)
    }
}

extension View {
    /// On the content of a scrolling page: the world moves up with it.
    func movesWorld(_ active: Bool) -> some View { modifier(FollowsScroll(active: active)) }
    func underVeil() -> some View { modifier(Veil()) }
}

/// The words round the big time: what it is above it, what it means below it.
struct ClockWords: View {
    let label: String
    let caption: String
    /// Where the clock's middle is on the design.
    var at = 165.0

    var body: some View {
        ZStack(alignment: .top) {
            line(label, .white.opacity(0.82)).fontWeight(.medium)
                .padding(.top, Design.y(at) - 77 * Design.scale)
            line(caption, .white.opacity(0.72))
                .padding(.top, Design.y(at) + 58 * Design.scale)
        }
        .frame(maxWidth: .infinity, alignment: .top)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
        .animation(Pace.page, value: label)
    }

    private func line(_ text: String, _ color: Color) -> some View {
        Text(text)
            .font(.body)
            .monospacedDigit()
            .foregroundStyle(color)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .minimumScaleFactor(0.75)
            .contentTransition(.numericText())
            .shadow(color: .black.opacity(0.45), radius: 7, y: 1)
            .padding(.horizontal, 24)
            .animation(.snappy(duration: 0.25), value: text)
    }
}

/// A round of glass with a symbol in it.
struct GlassButton: View {
    let symbol: String
    let label: String
    var bright = false
    var busy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Image(systemName: symbol).font(.system(size: 17, weight: .semibold)).opacity(busy ? 0 : 1)
                if busy { ProgressView().tint(bright ? .black : .white) }
            }
            .foregroundStyle(bright ? .black : .white)
            .frame(width: 46, height: 46)
            .background { if bright { Circle().fill(.white) } }
            .modifier(GlassIf(on: !bright))
            .contentShape(Circle())
        }
        .buttonStyle(PressStyle(scale: 0.86))
        .disabled(busy)
        .accessibilityLabel(busy ? "\(label), working" : label)
    }

    private struct GlassIf: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.stageGlass(Circle()) } else { content } }
    }
}
