import SwiftUI
import UIKit

/// Follows a finger resting on, or moving over, a view without ever taking the touch away from the page's scrolling.
///
/// A SwiftUI drag gesture that starts the moment a finger lands kept the page from scrolling whenever the finger landed on the
/// device, which is a third of the screen (found by the screenshot tests: a swipe that began on the device moved nothing). This
/// is a plain UIKit recogniser that is allowed to run alongside the scroll view's own, so both happen at once.
struct TouchTracker: UIViewRepresentable {
    /// The finger landed or moved: where it is in the view, and how big the view is.
    var onMove: (CGPoint, CGSize) -> Void
    /// The finger lifted, or something else took the touch: how far it travelled from where it landed.
    var onEnd: (CGSize) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.backgroundColor = .clear
        view.isAccessibilityElement = false
        let press = UILongPressGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.handle(_:)))
        press.minimumPressDuration = 0
        press.allowableMovement = .greatestFiniteMagnitude
        press.cancelsTouchesInView = false
        press.delaysTouchesBegan = false
        press.delaysTouchesEnded = false
        press.delegate = context.coordinator
        view.addGestureRecognizer(press)
        context.coordinator.onMove = onMove
        context.coordinator.onEnd = onEnd
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.onMove = onMove
        context.coordinator.onEnd = onEnd
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var onMove: (CGPoint, CGSize) -> Void = { _, _ in }
        var onEnd: (CGSize) -> Void = { _ in }
        private var start = CGPoint.zero

        /// Always: the page's scrolling must not have to wait for, or fail because of, this.
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            true
        }

        @objc func handle(_ press: UILongPressGestureRecognizer) {
            guard let view = press.view else { return }
            let point = press.location(in: view)
            switch press.state {
            case .began:
                start = point
                onMove(point, view.bounds.size)
            case .changed:
                onMove(point, view.bounds.size)
            case .ended, .cancelled, .failed:
                onEnd(CGSize(width: point.x - start.x, height: point.y - start.y))
            default:
                break
            }
        }
    }
}
