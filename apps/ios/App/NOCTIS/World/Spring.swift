import Foundation

/// Everything that moves in the world is one of these, so anything can be caught mid-flight.
struct Spring {
    var value: Double
    var target: Double
    var velocity = 0.0
    var stiffness: Double
    var damping: Double

    init(_ value: Double, _ stiffness: Double = 60, _ damping: Double = 15) {
        self.value = value
        target = value
        self.stiffness = stiffness
        self.damping = damping
    }

    var resting: Bool { velocity == 0 && value == target }

    mutating func step(_ dt: Double, still: Bool = false) {
        if resting { return }
        if still { jump(target); return }
        let h = dt / 4
        for _ in 0..<4 {
            velocity += ((target - value) * stiffness - velocity * damping) * h
            value += velocity * h
        }
        if abs(velocity) < 1e-4, abs(target - value) < 1e-4 { jump(target) }
    }

    mutating func jump(_ to: Double) {
        value = to
        target = to
        velocity = 0
    }

    mutating func feel(_ stiffness: Double, _ damping: Double) {
        self.stiffness = stiffness
        self.damping = damping
    }
}

func clamp(_ v: Double, _ a: Double, _ b: Double) -> Double { min(max(v, a), b) }
func mix(_ a: Double, _ b: Double, _ t: Double) -> Double { a + (b - a) * t }
func smooth(_ a: Double, _ b: Double, _ v: Double) -> Double {
    let t = clamp((v - a) / (b - a), 0, 1)
    return t * t * (3 - 2 * t)
}
