import Foundation

// MARK: - The eyes of NOCTIS

/// How the two eyes look at one moment. Personality comes from movement only (blink, glance, a small hop): there is never a
/// mouth, eyebrows or pupils.
public struct EyePose: Equatable, Sendable {
    /// -1 looks left, 1 looks right.
    public var lookX: Double
    /// -1 looks up, 1 looks down.
    public var lookY: Double
    /// 1 is open, about 0.06 is shut.
    public var open: Double
    /// 0 is at rest, -1 is the top of a hop.
    public var lift: Double
    /// Below 1 the eyes are squashed (wider, lower), above 1 stretched.
    public var squash: Double

    public init(lookX: Double = 0, lookY: Double = 0, open: Double = 1, lift: Double = 0, squash: Double = 1) {
        self.lookX = lookX
        self.lookY = lookY
        self.open = open
        self.lift = lift
        self.squash = squash
    }
}

public enum EyeMood: Equatable, Sendable {
    /// Awake: blinks and glances now and then.
    case rest
    /// Looks from side to side while NOCTIS works something out.
    case think
    /// Nearly shut, breathing slowly. Used when NOCTIS can't be reached.
    case sleep
}

/// One eye: a dome with a soft round top and a tighter rounded base.
public struct Dome: Equatable, Sendable {
    public var x: Double
    public var y: Double
    public var width: Double
    public var height: Double
    public var topRadiusX: Double
    public var topRadiusY: Double
    public var bottomRadius: Double

    public init(x: Double, y: Double, width: Double, height: Double, topRadiusX: Double, topRadiusY: Double, bottomRadius: Double) {
        self.x = x
        self.y = y
        self.width = width
        self.height = height
        self.topRadiusX = topRadiusX
        self.topRadiusY = topRadiusY
        self.bottomRadius = bottomRadius
    }

    /// A dome in a box: the same curves the eyes have, for shapes that echo them (the code cells).
    public static func shaped(x: Double, y: Double, width: Double, height: Double) -> Dome {
        Dome(x: x, y: y, width: width, height: height, topRadiusX: width / 2, topRadiusY: min(width / 2, height * 0.62),
             bottomRadius: min(width * 0.14, height * 0.3))
    }
}

public enum EyesLayout {
    /// The eyes (left, then right) for a pose, inside a box of this size. The same geometry as the Android app and the device.
    public static func domes(for pose: EyePose, width: Double, height: Double) -> [Dome] {
        let w = min(width * 0.27, height * 0.75)
        let gap = w * 0.95
        let baseH = w * 1.16
        let cy = height / 2 + pose.lift * w * 0.45 + pose.lookY * w * 0.22
        return [-1.0, 1.0].map { side in
            let turn = 1 + 0.07 * max(pose.lookX * side, 0)             // the eye on the side it looks to grows a little
            let ew = w * turn * min(max(2 - pose.squash, 0.9), 1.15)
            let eh = baseH * turn * pose.open * pose.squash
            let cx = width / 2 + side * (gap / 2 + w / 2) + pose.lookX * w * 0.42
            return Dome.shaped(x: cx - ew / 2, y: cy - eh / 2, width: ew, height: eh)
        }
    }
}

// MARK: - Moving them

/// Plays the eyes' behaviour over time: blinks (sometimes twice), glances, a squash now and then, a hop when asked, and
/// looking toward a touch or a tilt. Call `pose(at:)` once per frame with a steadily rising time in seconds. The same seed
/// gives the same behaviour, so it can be tested without a screen.
public final class EyesAnimator {
    /// How long after `hop()` the eyes land again: the moment for a haptic tap.
    public static let hopLandingDelay = 0.34

    public var mood: EyeMood {
        didSet { if mood != oldValue { moodChanged = true } }
    }
    /// With Reduce Motion on, the eyes stay still and a hop is one soft blink.
    public var reduceMotion: Bool

    private var rng: SplitMix64
    private let wakeUp: Bool

    private var started: Double?
    private var last = 0.0

    private var lookX = Spring(0), lookY = Spring(0), lift = Spring(0), squash = Spring(1), openBase = Spring(1)
    private var queue: [(at: Double, action: Action)] = []

    private var nextBlink = 0.0
    private var blinkStart: Double?
    private var blinksLeft = 0
    private var nextBehaviour = 0.0
    private var nextThink = 0.0
    private var thinkSide = 1.0
    private var moodChanged = true
    private var hopRequested = false
    private var external: (x: Double, y: Double)?
    private var sleepStart = 0.0

    private enum Action {
        case lookX(Double, stiffness: Double, ratio: Double)
        case lookY(Double, stiffness: Double, ratio: Double)
        case squash(Double, stiffness: Double, ratio: Double)
        case lift(Double, stiffness: Double, ratio: Double)
    }

    /// - Parameters:
    ///   - wakeUp: start with the eyes shut and open them a moment later (the welcome screen).
    public init(mood: EyeMood = .rest, seed: UInt64 = 1, reduceMotion: Bool = false, wakeUp: Bool = false) {
        self.mood = mood
        self.reduceMotion = reduceMotion
        self.rng = SplitMix64(seed: seed)
        self.wakeUp = wakeUp && !reduceMotion
    }

    /// Makes the eyes hop (a quick squash, a jump and a springy landing). With Reduce Motion it is one blink instead.
    public func hop() { hopRequested = true }

    /// Makes the eyes look toward a point, each of x and y from -1 to 1, until `releaseLook()`.
    public func look(x: Double, y: Double) {
        external = (min(max(x, -1), 1), min(max(y, -1), 1))
    }

    public func releaseLook() {
        guard external != nil else { return }
        external = nil
        lookX.set(0, stiffness: 160, ratio: 0.8)
        lookY.set(0, stiffness: 160, ratio: 0.8)
    }

    public func pose(at time: Double) -> EyePose {
        if reduceMotion { return reducedPose(at: time) }

        if started == nil { start(at: time) }
        else if time - last > 1.0 { resync(at: time) }
        let dt = min(max(time - last, 0), 0.05)
        last = max(last, time)

        if moodChanged { applyMood(at: time) }
        if hopRequested { hopRequested = false; startHop(at: time) }
        runQueue(at: time)
        scheduleBehaviour(at: time)

        if let e = external {
            lookX.set(e.x, stiffness: 150, ratio: 0.85)
            lookY.set(e.y, stiffness: 150, ratio: 0.85)
        }
        lookX.step(dt); lookY.step(dt); lift.step(dt); squash.step(dt); openBase.step(dt)

        var open = openBase.x * blink(at: time) * wake(at: time)
        open = min(max(open, 0.05), 1)
        var s = squash.x
        if mood == .sleep { s *= 1 + 0.02 * (1 - cos(2 * .pi * (time - sleepStart) / 5.0)) }   // slow breathing
        return EyePose(lookX: lookX.x, lookY: lookY.x, open: open, lift: lift.x, squash: s)
    }

    // MARK: Pieces

    private func reducedPose(at time: Double) -> EyePose {
        if started == nil { started = time }
        if hopRequested {                                              // one soft blink in place of a hop
            hopRequested = false
            blinkStart = time
            blinksLeft = 1
        }
        var open = mood == .sleep ? 0.12 : 1.0
        open *= blink(at: time)
        return EyePose(open: min(max(open, 0.05), 1))
    }

    private func start(at time: Double) {
        started = time
        last = time
        sleepStart = time
        nextBlink = time + rng.next(in: 2.4...6.5) + (wakeUp ? 1.2 : 0)
        nextBehaviour = time + rng.next(in: 2.8...6.2) + (wakeUp ? 1.2 : 0)
        nextThink = time
    }

    /// The clock jumped (the screen was off): forget what was planned and start the waiting again.
    private func resync(at time: Double) {
        queue.removeAll()
        blinkStart = nil
        blinksLeft = 0
        last = time
        nextBlink = time + rng.next(in: 1.2...3.0)
        nextBehaviour = time + rng.next(in: 2.0...4.0)
        nextThink = time
        lookX.set(0, stiffness: 160, ratio: 0.8)
        lookY.set(0, stiffness: 160, ratio: 0.8)
    }

    private func applyMood(at time: Double) {
        moodChanged = false
        queue.removeAll()
        blinkStart = nil
        blinksLeft = 0
        sleepStart = time
        switch mood {
        case .sleep:
            lookX.set(0, stiffness: 60, ratio: 1)
            lookY.set(0, stiffness: 60, ratio: 1)
            openBase.set(0.12, stiffness: 25, ratio: 1)                // about 0.6 s to close
        case .rest, .think:
            openBase.set(1, stiffness: 60, ratio: 1)
            nextBlink = time + rng.next(in: 1.0...3.0)
            nextThink = time
        }
    }

    private func startHop(at t: Double) {
        queue.append((t, .squash(0.82, stiffness: 900, ratio: 1)))
        queue.append((t + 0.11, .squash(1.08, stiffness: 260, ratio: 0.45)))
        queue.append((t + 0.36, .squash(1, stiffness: 300, ratio: 0.6)))
        queue.append((t, .lift(-1, stiffness: 700, ratio: 1)))
        queue.append((t + 0.17, .lift(0, stiffness: 230, ratio: 0.42)))
        queue.sort { $0.at < $1.at }
    }

    private func runQueue(at time: Double) {
        while let first = queue.first, first.at <= time {
            queue.removeFirst()
            switch first.action {
            case .lookX(let v, let k, let z): if external == nil { lookX.set(v, stiffness: k, ratio: z) }
            case .lookY(let v, let k, let z): if external == nil { lookY.set(v, stiffness: k, ratio: z) }
            case .squash(let v, let k, let z): squash.set(v, stiffness: k, ratio: z)
            case .lift(let v, let k, let z): lift.set(v, stiffness: k, ratio: z)
            }
        }
    }

    /// A new small behaviour now and then, as on the Android eyes.
    private func scheduleBehaviour(at time: Double) {
        switch mood {
        case .sleep:
            return
        case .think:
            if time >= nextThink && external == nil {
                lookX.set(0.8 * thinkSide, stiffness: 120, ratio: 0.8)
                thinkSide = -thinkSide
                nextThink = time + 0.5
            }
        case .rest:
            guard time >= nextBehaviour, queue.allSatisfy({ if case .lookX = $0.action { return false } else { return true } }) else { return }
            let t = time
            var length = 0.6
            switch rng.next(below: 5) {
            case 0:                                                    // a look to one side, then the other
                queue.append((t, .lookX(-0.85, stiffness: 160, ratio: 0.75)))
                queue.append((t + 0.9, .lookX(0.85, stiffness: 160, ratio: 0.75)))
                queue.append((t + 1.6, .lookX(0, stiffness: 160, ratio: 0.8)))
                length = 2.2
            case 1:                                                    // a look up
                queue.append((t, .lookY(-0.6, stiffness: 160, ratio: 0.8)))
                queue.append((t + 1.1, .lookY(0, stiffness: 160, ratio: 0.8)))
                length = 1.5
            case 2:                                                    // a glance to one side
                queue.append((t, .lookX(rng.next(below: 2) == 0 ? 0.7 : -0.7, stiffness: 140, ratio: 0.8)))
                queue.append((t + 1.5, .lookX(0, stiffness: 160, ratio: 0.8)))
                length = 2.0
            case 3:                                                    // a small squash and settle
                queue.append((t, .squash(0.88, stiffness: 900, ratio: 1)))
                queue.append((t + 0.14, .squash(1, stiffness: 300, ratio: 0.4)))
                length = 0.8
            default:
                break
            }
            queue.sort { $0.at < $1.at }
            nextBehaviour = time + length + rng.next(in: 2.8...6.2)
        }
    }

    /// 1 when open; dips to about 0.06 and back over 0.2 s. Sometimes twice.
    private func blink(at time: Double) -> Double {
        if blinkStart == nil, mood != .sleep, !reduceMotion, time >= nextBlink {
            blinkStart = time
            blinksLeft = rng.next(in: 0...1) < 0.22 ? 2 : 1
        }
        guard var start = blinkStart else { return 1 }
        var e = time - start
        while e >= 0.20 {                                              // this blink is over
            blinksLeft -= 1
            if blinksLeft <= 0 {
                blinkStart = nil
                nextBlink = time + rng.next(in: 2.4...6.5)
                return 1
            }
            start += 0.29                                              // 0.2 s blink and a 0.09 s pause
            blinkStart = start
            e = time - start
        }
        if e < 0 { return 1 }
        if e < 0.08 { return 1 - 0.94 * Self.ease(e / 0.08) }
        return 0.06 + 0.94 * Self.ease((e - 0.08) / 0.12)
    }

    /// Shut at first, then open (the welcome screen).
    private func wake(at time: Double) -> Double {
        guard wakeUp, let s = started else { return 1 }
        let e = time - s
        if e < 0.5 { return 0.06 }
        if e < 1.1 { return 0.06 + 0.94 * Self.ease((e - 0.5) / 0.6) }
        return 1
    }

    private static func ease(_ x: Double) -> Double {
        let t = min(max(x, 0), 1)
        return t * t * (3 - 2 * t)
    }
}

// MARK: - Small helpers

/// A mass on a spring, stepped by hand. `stiffness` is k and `ratio` the damping ratio (1 is critical).
struct Spring {
    var x: Double
    var v = 0.0
    var target: Double
    var stiffness = 160.0
    var damping = 2 * 0.8 * 160.0.squareRoot()

    init(_ value: Double) {
        x = value
        target = value
    }

    mutating func set(_ target: Double, stiffness k: Double, ratio z: Double) {
        self.target = target
        stiffness = k
        damping = 2 * z * k.squareRoot()
    }

    mutating func step(_ dt: Double) {
        var remaining = dt
        while remaining > 1e-9 {
            let h = min(remaining, 1.0 / 240.0)
            v += (-stiffness * (x - target) - damping * v) * h
            x += v * h
            remaining -= h
        }
    }
}

/// A small seeded random source (SplitMix64), so behaviour can be repeated exactly.
public struct SplitMix64: Sendable {
    private var state: UInt64

    public init(seed: UInt64) { state = seed &+ 0x9E3779B97F4A7C15 }

    public mutating func next() -> UInt64 {
        state = state &+ 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }

    /// 0 up to (not including) 1.
    public mutating func unit() -> Double { Double(next() >> 11) / Double(1 << 53) }

    public mutating func next(in range: ClosedRange<Double>) -> Double { range.lowerBound + unit() * (range.upperBound - range.lowerBound) }

    public mutating func next(below n: Int) -> Int { Int(unit() * Double(n)) }
}

// MARK: - The case

/// The fine speckle of the recycled-filament case: the same points every time, so the device always looks the same.
public enum CaseSpeckle {
    public struct Speck: Equatable, Sendable {
        /// Where, from 0 to 1 across and down the case.
        public var x: Double
        public var y: Double
        /// 0 to 1: bigger and darker as it goes up.
        public var k: Double
    }

    public static func points(count: Int = 170, seed: UInt64 = 7) -> [Speck] {
        var rng = SplitMix64(seed: seed)
        return (0..<count).map { _ in Speck(x: rng.unit(), y: rng.unit(), k: rng.unit()) }
    }
}
