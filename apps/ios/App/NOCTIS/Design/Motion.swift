import CoreMotion
import SwiftUI
import NoctisCore

/// How the phone is tilted, turned into a gentle look direction for the eyes. It reads the motion sensors, which need no
/// permission, and only while an eye is on screen. Used on the main thread only.
final class MotionSource: @unchecked Sendable {
    static let shared = MotionSource()

    private let manager = CMMotionManager()
    private var users = 0
    private var baseline: (x: Double, y: Double)?

    /// Where the eyes would look, each of x and y from -0.8 to 0.8, smoothed. Zero when the phone is held as it has been.
    private(set) var vector: (x: Double, y: Double) = (0, 0)

    /// How far a tilt has to go before the eyes follow it.
    static let deadZone = 0.14

    func acquire() {
        users += 1
        guard users == 1, manager.isDeviceMotionAvailable else { return }
        baseline = nil
        manager.deviceMotionUpdateInterval = 1.0 / 30.0
        manager.startDeviceMotionUpdates(to: .main) { [weak self] motion, _ in
            guard let self, let gravity = motion?.gravity else { return }
            self.receive(x: gravity.x, y: gravity.y)
        }
    }

    func release() {
        users = max(0, users - 1)
        guard users == 0 else { return }
        manager.stopDeviceMotionUpdates()
        vector = (0, 0)
        baseline = nil
    }

    /// One reading of gravity in the phone's own axes (x to the right, y up the screen).
    func receive(x gx: Double, y gy: Double) {
        // How the phone is usually held drifts in slowly, so only a change of angle counts.
        let base = baseline ?? (gx, gy)
        let next = (base.0 + (gx - base.0) * 0.012, base.1 + (gy - base.1) * 0.012)
        baseline = next
        let gain = 2.6, limit = 0.8
        let tx = min(max((gx - next.0) * gain, -limit), limit)
        let ty = min(max(-(gy - next.1) * gain, -limit), limit)
        vector = (vector.x + (tx - vector.x) * 0.2, vector.y + (ty - vector.y) * 0.2)
    }
}

/// One pair of eyes and what moves them: the animation itself, a finger on the screen, the phone's tilt.
/// Not tied to an actor: it is read once per frame while drawing.
final class EyesController {
    let animator: EyesAnimator
    private var touch: (x: Double, y: Double)?
    private var tilting = false
    private var useTilt = false

    init(mood: EyeMood = .rest, seed: UInt64 = 1, wakeUp: Bool = false) {
        animator = EyesAnimator(mood: mood, seed: seed, wakeUp: wakeUp)
    }

    /// Follows the phone's tilt while this is on (the sensors run only then).
    func setTilt(_ on: Bool) {
        guard on != useTilt else { return }
        useTilt = on
        if on {
            MotionSource.shared.acquire()
        } else {
            MotionSource.shared.release()
            tilting = false
            if touch == nil { animator.releaseLook() }
        }
    }

    deinit {
        if useTilt { MotionSource.shared.release() }
    }

    /// The eyes look toward a place on the device, x and y from -1 to 1 around its middle.
    func lookToward(x: Double, y: Double) {
        touch = (x, y)
        animator.look(x: x, y: y)
    }

    func lookAway() {
        touch = nil
        if !tilting { animator.releaseLook() }
    }

    /// Hops, and taps back when the eyes land.
    func hop() {
        animator.hop()
        guard !animator.reduceMotion else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(EyesAnimator.hopLandingDelay))
            Haptics.land()
        }
    }

    /// The pose for this frame.
    func pose(at time: Double) -> EyePose {
        if useTilt, touch == nil, !animator.reduceMotion {
            let v = MotionSource.shared.vector
            let size = (v.x * v.x + v.y * v.y).squareRoot()
            if size > MotionSource.deadZone {
                tilting = true
                animator.look(x: v.x, y: v.y)
            } else if tilting, size < MotionSource.deadZone * 0.5 {
                tilting = false
                animator.releaseLook()
            }
        }
        return animator.pose(at: time)
    }
}

/// The app's speeds. Every one-off animation uses one of them; only the loops that breathe (the eyes, a pulsing dot,
/// the code box waiting) use `ambient`. Reduce Motion is checked where each is used.
enum Pace {
    /// 120 ms: a press, a focus ring, a chevron.
    static let instant = Animation.easeOut(duration: 0.12)
    /// 200 ms: something on the screen changes state (a switch, a dropdown, a selection).
    static let state = Animation.snappy(duration: 0.2)
    /// 320 ms: a page, a step or a whole section arrives or leaves.
    static let page = Animation.smooth(duration: 0.32)
    /// Something a finger let go of: it springs home with one small overshoot.
    static let touch = Animation.spring(duration: 0.32, bounce: 0.38)
    /// Something that has travelled comes to rest.
    static let settle = Animation.spring(duration: 0.52, bounce: 0.24)
    /// A part of a page arriving; each part starts a beat after the one before it.
    static func arrive(_ index: Int) -> Animation { .spring(duration: 0.62, bounce: 0.18).delay(0.055 * Double(min(index, 9))) }
    /// The sunrise only: the slow light of a night ending.
    static let sunrise = Animation.easeOut(duration: 2.4)
    /// How long "Hold to end the night" must be held. A duration of the gesture, not an animation speed.
    static let holdSeconds = 1.0

    /// A slow loop that never ends: breathing eyes, a pulsing dot.
    static func ambient(_ seconds: Double, reverses: Bool = true) -> Animation {
        .easeInOut(duration: seconds).repeatForever(autoreverses: reverses)
    }
}
