import SwiftUI
import UIKit

/// Reads a finger sliding along something, inside a page that scrolls. A sideways slide or a short hold is for the picture;
/// a vertical swipe always belongs to the page. SwiftUI's own drag gesture can't promise that on every iOS version, so this
/// uses the recognisers the scroll view itself is made of. It is invisible: put it over what it reads.
struct ScrubPad: UIViewRepresentable {
    /// Where the finger is, and how big the pad is.
    struct Spot {
        let point: CGPoint
        let size: CGSize

        /// Which of `count` equal columns the finger is in.
        func column(of count: Int) -> Int {
            guard size.width > 0, count > 0 else { return 0 }
            return min(max(Int(point.x / size.width * CGFloat(count)), 0), count - 1)
        }

        /// Which of `count` equal rows the finger is in.
        func row(of count: Int) -> Int {
            guard size.height > 0, count > 0 else { return 0 }
            return min(max(Int(point.y / size.height * CGFloat(count)), 0), count - 1)
        }
    }

    /// The finger slides, or has rested long enough to mean it.
    var onMove: (Spot) -> Void
    /// The slide ended where the finger lifted.
    var onEnd: (Spot) -> Void = { _ in }
    var onTap: (Spot) -> Void
    /// The finger landed; it may still turn out to be the page scrolling.
    var onDown: (Spot) -> Void = { _ in }
    /// The finger is gone, or the page took it, without a slide.
    var onLift: () -> Void = {}
    /// Something else took a slide that had begun (an alert, the app leaving).
    var onCancel: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> Pad {
        let pad = Pad()
        pad.backgroundColor = .clear
        pad.isAccessibilityElement = false
        let coordinator = context.coordinator
        let pan = UIPanGestureRecognizer(target: coordinator, action: #selector(Coordinator.slide(_:)))
        pan.maximumNumberOfTouches = 1
        let hold = UILongPressGestureRecognizer(target: coordinator, action: #selector(Coordinator.slide(_:)))
        hold.minimumPressDuration = 0.22
        let tap = UITapGestureRecognizer(target: coordinator, action: #selector(Coordinator.tap(_:)))
        for recogniser in [pan, hold, tap] as [UIGestureRecognizer] {
            recogniser.cancelsTouchesInView = false
            recogniser.delegate = coordinator
            pad.addGestureRecognizer(recogniser)
        }
        pad.down = { [weak coordinator] in coordinator?.pad.onDown($0) }
        pad.lifted = { [weak coordinator] in coordinator?.lifted() }
        return pad
    }

    func updateUIView(_ uiView: Pad, context: Context) { context.coordinator.pad = self }

    /// Says when a finger lands and leaves, before any recogniser has made up its mind.
    final class Pad: UIView {
        var down: (Spot) -> Void = { _ in }
        var lifted: () -> Void = {}

        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
            guard let touch = touches.first else { return }
            down(Spot(point: touch.location(in: self), size: bounds.size))
        }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {}
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { lifted() }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { lifted() }
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var pad: ScrubPad
        private var sliding = false

        init(_ pad: ScrubPad) { self.pad = pad }

        func lifted() { if !sliding { pad.onLift() } }

        /// Only a sideways pan is ours.
        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
            let v = pan.velocity(in: pan.view)
            return abs(v.x) > abs(v.y) * 1.15
        }

        /// The page waits for that answer before it scrolls: it comes with the finger's first few points.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            gestureRecognizer is UIPanGestureRecognizer && otherGestureRecognizer is UIPanGestureRecognizer
                && !(otherGestureRecognizer is UIScreenEdgePanGestureRecognizer)
        }

        @objc func slide(_ recogniser: UIGestureRecognizer) {
            guard let view = recogniser.view else { return }
            let spot = Spot(point: recogniser.location(in: view), size: view.bounds.size)
            switch recogniser.state {
            case .began:
                sliding = true
                pad.onMove(spot)
            case .changed:
                pad.onMove(spot)
            case .ended:
                sliding = false
                pad.onEnd(spot)
            case .cancelled:
                sliding = false
                pad.onLift()
                pad.onCancel()
            default:
                break
            }
        }

        @objc func tap(_ recogniser: UITapGestureRecognizer) {
            guard let view = recogniser.view else { return }
            pad.onTap(Spot(point: recogniser.location(in: view), size: view.bounds.size))
        }
    }
}

// MARK: - Seen

/// Says when a part of the page is really on the screen. A page builds all its parts at once, so `onAppear` alone would let a
/// chart further down draw itself where nobody is looking.
private struct Watched: ViewModifier {
    let change: (Bool) -> Void

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Bool.self) { proxy in
            let top = proxy.frame(in: .scrollView).minY
            let port = proxy.bounds(of: .scrollView)?.height ?? .infinity
            return top + min(proxy.size.height * 0.4, 130) < port && top + proxy.size.height > 0
        } action: { change($0) }
    }
}

private struct FirstSeen: ViewModifier {
    let action: () -> Void
    @State private var done = false

    func body(content: Content) -> some View {
        content.modifier(Watched { seen in
            guard seen, !done else { return }
            done = true
            action()
        })
    }
}

extension View {
    /// Each time this comes onto the screen (true) or leaves it (false).
    func onSeen(_ change: @escaping (Bool) -> Void) -> some View { modifier(Watched(change: change)) }

    /// Once, when this first comes onto the screen: the moment for a chart to draw itself.
    func whenFirstSeen(_ action: @escaping () -> Void) -> some View { modifier(FirstSeen(action: action)) }
}
