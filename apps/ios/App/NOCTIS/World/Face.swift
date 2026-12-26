import Foundation

/// NOCTIS's face, alive. It breathes, blinks (sometimes twice), lets its eyes wander, glances about and turns a little to
/// follow them, looks where a finger is, laughs when it is tapped, loses patience when it is tapped too much, gets heavy eyelids
/// late in the evening and yawns. Every part is a spring, so one feeling runs into the next.
struct FaceLife {
    enum Feeling: Equatable { case open, happy, sleepy, asleep, sad, curious }

    /// How it takes being poked, from a giggle to fury.
    enum Temper: Int, CaseIterable { case giggle, hey, annoyed, angry, furious }

    enum Act: Equatable { case blink, wink, giggle, surprise, nod, yawn, proud, cross(Double) }

    var feeling = Feeling.open { didSet { if feeling != oldValue { settle() } } }

    private(set) var left = Spring(0, 210, 22), right = Spring(0, 210, 22)
    private(set) var smile = Spring(0, 170, 19), slant = Spring(0, 150, 18)
    private(set) var x = Spring(0, 190, 22), y = Spring(0, 190, 22)
    private(set) var lean = Spring(0, 90, 11), size = Spring(1, 180, 13), wide = Spring(1, 200, 16)
    /// How far the whole device turns after its eyes, in radians.
    private(set) var turn = Spring(0, 26, 9)

    private var clock = 0.0
    private var lid = 0.0, lids = 0, winking = false
    private var nextBlink = 2.2, nextLook = 1.4, nextGlance = 6.0, nextYawn = 24.0
    private var gaze = (x: 0.0, y: 0.0)
    /// Something it is looking at for now, and until when.
    private var attention: (x: Double, y: Double, until: Double)?
    private var script: [(at: Double, run: (inout FaceLife) -> Void)] = []
    private var pokes = 0, lastPoke = -10.0

    private var restOpen: Double {
        switch feeling {
        case .open, .curious: return 1
        case .happy: return 0.96
        case .sleepy: return 0.5
        case .asleep: return 0
        case .sad: return 0.62
        }
    }

    private mutating func settle() {
        left.target = restOpen
        right.target = restOpen
        smile.target = feeling == .happy ? 1 : 0
        slant.target = feeling == .sad ? -0.68 : 0
        size.target = 1
        wide.target = 1
        lean.target = 0
        if feeling == .asleep { gaze = (0, 0); turn.target = 0 }
    }

    /// Looks at a place for `seconds`: x right and y up, each from -1 to 1.
    mutating func look(_ lx: Double, _ ly: Double, for seconds: Double = 0.7) {
        attention = (clamp(lx, -1, 1), clamp(ly, -1, 1), clock + seconds)
    }

    mutating func act(_ what: Act) {
        guard feeling != .asleep || what == .surprise else { return }
        script.removeAll()
        switch what {
        case .blink:
            blink()
        case .wink:
            winking = true
            blink()
            smile.target = 0.75
            lean.target = 0.09
            later(0.75) { $0.settle() }
        case .giggle:
            smile.target = 1
            size.velocity += 1.6
            for i in 0..<4 { later(0.09 * Double(i)) { $0.lean.velocity += i % 2 == 0 ? 2.1 : -2.1 } }
            later(0.95) { $0.settle() }
        case .surprise:
            left.target = 1.22
            right.target = 1.22
            wide.target = 1.08
            size.velocity += 1.2
            later(0.6) { $0.settle(); $0.blink() }
        case .nod:
            look(0, -0.7, for: 0.18)
            later(0.18) { $0.look(0, 0.35, for: 0.2) }
            later(0.38) { $0.blink() }
        case .yawn:
            left.target = 0.24
            right.target = 0.24
            wide.target = 1.12
            size.target = 1.05
            look(0, 0.5, for: 1.3)
            later(1.3) { $0.settle(); $0.blink(2) }
        case .proud:
            smile.target = 1
            size.velocity += 2
            look(0, 0.5, for: 1.5)
            later(1.7) { $0.settle(); $0.blink() }
        case .cross(let k):
            slant.target = 0.45 + 0.5 * k
            left.target = 0.86 - 0.12 * k
            right.target = 0.86 - 0.12 * k
            smile.target = 0
            for i in 0..<Int(2 + 5 * k) { later(0.06 * Double(i)) { $0.lean.velocity += (i % 2 == 0 ? 2.4 : -2.4) * (0.4 + k) } }
            later(1.1 + k) { $0.settle(); $0.blink() }
        }
    }

    /// A finger poked it. Now and then is funny; again and again is not.
    mutating func poke() -> Temper {
        pokes = clock - lastPoke < 1.6 ? pokes + 1 : 0
        lastPoke = clock
        let temper: Temper = pokes < 3 ? .giggle : pokes < 5 ? .hey : pokes < 8 ? .annoyed : pokes < 11 ? .angry : .furious
        switch temper {
        case .giggle: act(pokes == 1 ? .wink : .giggle)
        case .hey: act(.surprise)
        case .annoyed: act(.cross(0.2))
        case .angry: act(.cross(0.6))
        case .furious: act(.cross(1))
        }
        return temper
    }

    private mutating func later(_ seconds: Double, _ run: @escaping (inout FaceLife) -> Void) { script.append((clock + seconds, run)) }

    private mutating func blink(_ times: Int = 1) {
        lids = times
        if lid <= 0 { lid = 1 }
    }

    /// - Parameter still: Reduce Motion is on, or a picture is being taken: the face holds its feeling and nothing wanders.
    mutating func step(_ dt: Double, still: Bool) {
        clock += dt
        if !script.isEmpty {
            let due = script.filter { $0.at <= clock }
            script.removeAll { $0.at <= clock }
            for item in due { item.run(&self) }
        }
        // Sad, it only blinks: no glancing about.
        if !still && feeling != .asleep {
            if feeling != .sad { live() } else if clock > nextBlink {
                nextBlink = clock + .random(in: 4...8)
                blink()
            }
        }

        var to = feeling == .sad ? (x: 0.0, y: -0.75) : gaze
        if let a = attention {
            if a.until > clock { to = (a.x, a.y) } else { attention = nil }
        }
        if feeling == .asleep { to = (0, -0.25) }
        x.target = to.x * 0.95
        y.target = to.y * 0.62
        turn.target = still ? 0 : to.x * 0.13

        left.step(dt, still: still); right.step(dt, still: still); smile.step(dt, still: still); slant.step(dt, still: still)
        x.step(dt, still: still); y.step(dt, still: still); lean.step(dt, still: still); size.step(dt, still: still)
        wide.step(dt, still: still); turn.step(dt, still: still)
        if lid > 0 {
            lid -= dt * (feeling == .sleepy ? 3.2 : 7.2)
            if lid <= 0 {
                lids -= 1
                lid = lids > 0 ? 1 : 0
                if lids <= 0 { winking = false }
            }
        }
    }

    private mutating func live() {
        if clock > nextBlink {
            nextBlink = clock + .random(in: 2.4...6.2)
            blink(Int.random(in: 0..<5) == 0 ? 2 : 1)
        }
        if clock > nextLook {
            // The eyes never quite hold still.
            nextLook = clock + .random(in: 0.9...2.8)
            gaze = (gaze.x * 0.4 + .random(in: -0.13...0.13), gaze.y * 0.4 + .random(in: -0.08...0.1))
        }
        if clock > nextGlance {
            nextGlance = clock + .random(in: 5...11)
            nextLook = clock + .random(in: 0.9...1.7)
            gaze = (.random(in: 0.45...0.95) * (Bool.random() ? 1 : -1), .random(in: -0.2...0.55))
            if Bool.random() { blink() }
        }
        if feeling == .sleepy, clock > nextYawn {
            nextYawn = clock + .random(in: 22...40)
            act(.yawn)
        }
    }

    /// What the shader draws, with a slow breath in it.
    func pose(at t: Double) -> (left: SIMD4<Float>, right: SIMD4<Float>, gaze: SIMD4<Float>) {
        let shut = lid > 0 ? sin(lid * .pi) * 0.97 : 0
        let breath = 1 + 0.012 * sin(t * 1.15)
        // The eye on the side it looks to is nearer, and a little larger.
        let near = x.value * 0.07
        func eye(_ open: Double, _ side: Double, _ closing: Double) -> SIMD4<Float> {
            let o = max(0, open * (1 - closing)) * breath * (1 + near * side)
            return SIMD4(Float(o), Float(clamp(smile.value, 0, 1) * (1 - closing)), Float(slant.value),
                         Float(wide.value * (1 + near * side) * (1 + closing * 0.07)))
        }
        return (eye(left.value, -1, winking ? 0 : shut), eye(right.value, 1, shut),
                SIMD4(Float(x.value), Float(y.value + 0.02 * sin(t * 1.15)), Float(lean.value), Float(size.value)))
    }
}
