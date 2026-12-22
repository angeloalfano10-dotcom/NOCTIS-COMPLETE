import Foundation

/// Pulling the big time with a finger. It keeps the speed it is given, clicks through five minutes at a time, and takes the sky
/// along to that hour. When it comes to rest the time is chosen.
@MainActor @Observable
final class TimeGrab {
    /// The time under the finger, in minutes after midnight. Nil when nobody is turning it.
    private(set) var minutes: Int?
    @ObservationIgnored var chose: (Int) -> Void = { _ in }
    /// Wake times that fall between two sleep cycles: they feel different to pass.
    @ObservationIgnored var easy: Set<Int> = []

    @ObservationIgnored private var speed = 0.0
    @ObservationIgnored private var held = false
    @ObservationIgnored private var last = 0
    @ObservationIgnored private var toDay = 0.0
    @ObservationIgnored private var lastMove = Date.distantPast
    private var world: World { .shared }

    private static func five(_ v: Double) -> Int { Int((v / 5).rounded()) * 5 }
    private static func day(_ v: Int) -> Int { ((v % 1440) + 1440) % 1440 }

    /// - Parameter start: the time shown now, in minutes after midnight.
    func begin(at start: Int) {
        world.show(time: Double(start), jump: true)
        held = true
        speed = 0
        last = Self.five(world.clock.value)
        minutes = Self.day(last)
        // The sky goes to the coming morning, not back to the last one.
        world.visiting = true
        let morning = Double(start) > world.now ? Double(start) : Double(start) + 1440
        toDay = 1440 * ((morning - world.clock.value) / 1440).rounded()
        world.faint.target = 1
        world.day.feel(90, 19)
        world.clockHeld = true
        lastMove = Date()
        Haptics.selection()
        world.painters[ObjectIdentifier(self)] = { [weak self] dt in self?.step(dt) }
    }

    func drag(by points: Double) {
        guard held else { return }
        let dt = max(Date().timeIntervalSince(lastMove), 0.004), turn = -points * 0.62
        lastMove = Date()
        world.clock.jump(world.clock.value + turn)
        speed = speed * 0.65 + turn / dt * 0.35
        world.stir()
    }

    func letGo() {
        guard held else { return }
        held = false
        world.clockHeld = false
        if Date().timeIntervalSince(lastMove) > 0.09 { speed = 0 }
        speed = clamp(speed, -1600, 1600)
    }

    func cancel() {
        held = false
        minutes = nil
        world.clockHeld = false
        world.painters[ObjectIdentifier(self)] = nil
    }

    private func step(_ dt: Double) {
        world.stir()
        if !held {
            var v = world.clock.value + speed * dt
            speed *= exp(-dt * 3.1)
            let goal = Double(Self.five(v))
            if abs(speed) < 26 {
                v += (goal - v) * (1 - exp(-dt * 13))
                speed *= 0.82
            }
            world.clock.jump(v)
            if abs(v - goal) < 0.05, abs(speed) < 2 {
                world.clock.jump(goal)
                world.day.target = goal + toDay
                let chosen = Self.day(Int(goal))
                cancel()
                Haptics.land()
                chose(chosen)
                return
            }
        }
        let now = Self.five(world.clock.value)
        if now != last {
            last = now
            let time = Self.day(now)
            minutes = time
            if easy.contains(time) { Haptics.land() } else if time % 60 == 0 { Haptics.hour() } else { Haptics.tick() }
        }
        world.day.target = world.clock.value + toDay
    }
}
