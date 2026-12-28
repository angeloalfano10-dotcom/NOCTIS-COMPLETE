import SwiftUI
import UIKit
import NoctisCore

/// The world on the screen: the sky, the clock in front of it, the mountains, the lake and NOCTIS in front of that. There is one,
/// and it moves to whichever page is showing, so nothing is ever drawn twice and nothing ever jumps.
@MainActor
final class WorldView: UIView {
    static let shared = WorldView()

    private final class MetalView: UIView {
        override class var layerClass: AnyClass { CAMetalLayer.self }
        var metal: CAMetalLayer { layer as! CAMetalLayer }
    }

    private let sky = MetalView(), stage = MetalView(), clock = ClockFace()
    private var link: CADisplayLink?
    private var last = 0.0
    /// The motion sensor is on for the world.
    private var leans = false
    /// What was drawn last, while the world stands still, and when.
    private var drawn: WorldFrame?
    private var drawnAt = 0.0
    private var world: World { .shared }

    private init() {
        super.init(frame: .zero)
        backgroundColor = .black
        isUserInteractionEnabled = false
        accessibilityElementsHidden = true
        for view in [sky, stage] {
            view.metal.device = WorldRenderer.shared?.device
            view.metal.pixelFormat = .bgra8Unorm
            view.metal.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            view.metal.framebufferOnly = true
        }
        stage.backgroundColor = .clear
        stage.metal.isOpaque = false
        sky.metal.isOpaque = true
        addSubview(sky)
        addSubview(clock)
        addSubview(stage)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(pause), name: UIApplication.didEnterBackgroundNotification, object: nil)
        center.addObserver(self, selector: #selector(resume), name: UIApplication.willEnterForegroundNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("Made in code") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0, bounds.height > 0 else { return }
        sky.frame = bounds
        stage.frame = bounds
        let points = traitCollection.displayScale
        // The sky is soft: two pixels to a point are plenty. NOCTIS and the peaks get more.
        set(sky.metal, min(points, 2))
        set(stage.metal, min(points, 2.5))
        world.pageHeight = Double(bounds.height / bounds.width) * 402
        // The layers may have a new size: draw again even when nothing in the world moved.
        drawn = nil
        world.stir()
    }

    private func set(_ layer: CAMetalLayer, _ scale: CGFloat) {
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        layer.contentsScale = scale
        if layer.drawableSize != size { layer.drawableSize = size }
    }

    /// Whether NOCTIS is on the screen, for whoever wants to show something on it.
    var canBeSeen: Bool { window != nil && World.shared.scroll < 200 && ![World.Place.sleep, .nights, .night].contains(World.shared.place) }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? pause() : resume()
    }

    @objc private func pause() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        lean(false)
    }

    /// The motion sensor runs only while something follows it: never with Reduce Motion.
    private func lean(_ on: Bool) {
        guard on != leans else { return }
        leans = on
        if on { MotionSource.shared.acquire() } else { MotionSource.shared.release() }
    }

    @objc private func resume() {
        guard link == nil, window != nil else { return }
        last = 0
        drawn = nil
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.add(to: .main, forMode: .common)
        link = made
        lean(!world.still)
        world.stir()
    }

    @objc private func tick(_ link: CADisplayLink) {
        // Quick while something moves, quiet while it only breathes, and quieter still when nobody would see the difference.
        let calm = !world.busy, slow = world.drowsy || (calm && world.still)
        let dt = last == 0 ? 1.0 / 60 : min(max(link.targetTimestamp - last, 0.001), slow ? 0.1 : 0.05)
        last = link.targetTimestamp
        lean(!world.still)
        let rate = slow ? CAFrameRateRange(minimum: 10, maximum: 15, preferred: 15)
            : calm ? CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
            : ProcessInfo.processInfo.isLowPowerModeEnabled ? CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            : CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        if link.preferredFrameRateRange != rate { link.preferredFrameRateRange = rate }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        world.step(dt)
        clock.paint(world, scale: bounds.width / 402, dt: dt)
        let gone = CGFloat(1 - smooth(90, 330, world.scroll))
        if stage.alpha != gone {
            stage.alpha = gone
            sky.alpha = gone
        }
        CATransaction.commit()
        guard gone > 0.01 else { return }
        let frame = world.frame()
        // Standing still, the picture on the screen stays until something in it changes. It is still drawn again once a second:
        // a frame the phone dropped, at launch say, would otherwise stay without its mountains.
        if world.still, calm, link.targetTimestamp - drawnAt < 1, let drawn, frame.looks(like: drawn) { return }
        let sent = WorldRenderer.shared?.draw(frame, sky: sky.metal, stage: stage.metal) ?? false
        drawn = sent && world.still ? frame : nil
        drawnAt = link.targetTimestamp
    }
}

/// Puts the world behind a page. The active page that came on screen last has it. The sky takes the weather from the app.
struct WorldBackdrop: View {
    private let active: Bool
    @Environment(AppModel.self) private var model: AppModel?

    init(active: Bool = true) { self.active = active }

    var body: some View { WorldSurface(active: active, weather: model?.current?.condition) }
}

private struct WorldSurface: UIViewRepresentable {
    var active: Bool
    var weather: SkyCondition?

    final class Holder: UIView {
        private static let all = NSHashTable<Holder>.weakObjects()
        private static var count = 0
        private var order = 0
        var active = false {
            didSet {
                guard active != oldValue else { return }
                if active { step() }
                Self.settle()
            }
        }

        private func step() {
            Self.count += 1
            order = Self.count
        }

        private static func settle() {
            let next = all.allObjects.filter { $0.active && $0.window != nil }.max { $0.order < $1.order }
            guard let next, WorldView.shared.superview !== next else { return }
            next.addSubview(WorldView.shared)
            WorldView.shared.frame = next.bounds
            WorldView.shared.layoutIfNeeded()
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            if window != nil {
                step()
                Self.all.add(self)
            }
            Self.settle()
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            if WorldView.shared.superview === self { WorldView.shared.frame = bounds }
        }
    }

    func makeUIView(context: Context) -> Holder {
        let view = Holder()
        view.backgroundColor = .black
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        return view
    }

    func updateUIView(_ view: Holder, context: Context) {
        World.shared.weather(weather)
        view.active = active
    }
}
