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
        world.stir()
    }

    private func set(_ layer: CAMetalLayer, _ scale: CGFloat) {
        let size = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        layer.contentsScale = scale
        if layer.drawableSize != size { layer.drawableSize = size }
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        window == nil ? pause() : resume()
    }

    @objc private func pause() {
        guard let link else { return }
        link.invalidate()
        self.link = nil
        MotionSource.shared.release()
    }

    @objc private func resume() {
        guard link == nil, window != nil else { return }
        last = 0
        let made = CADisplayLink(target: self, selector: #selector(tick))
        made.add(to: .main, forMode: .common)
        link = made
        MotionSource.shared.acquire()
        world.stir()
    }

    @objc private func tick(_ link: CADisplayLink) {
        let dt = last == 0 ? 1.0 / 60 : min(max(link.targetTimestamp - last, 0.001), 0.05)
        last = link.targetTimestamp
        // Quick while something moves, quiet while it only breathes.
        let calm = !world.busy
        let rate = calm ? CAFrameRateRange(minimum: 20, maximum: 30, preferred: 30)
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
        WorldRenderer.shared?.draw(world.frame(), sky: sky.metal, stage: stage.metal)
    }
}

/// Puts the world behind a page. Only the page that is `active` holds it.
struct WorldBackdrop: UIViewRepresentable {
    var active = true

    final class Holder: UIView {
        var active = false

        func take() {
            guard active, window != nil else { return }
            let world = WorldView.shared
            if world.superview !== self {
                addSubview(world)
                world.frame = bounds
                world.layoutIfNeeded()
            }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            take()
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
        view.active = active
        // After every page has heard who is active.
        DispatchQueue.main.async { view.take() }
    }
}
