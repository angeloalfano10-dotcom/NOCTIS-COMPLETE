import Foundation
import NoctisCore
import simd

/// One place, never a cut. Every page is only a different place to stand and a different time of day, so going somewhere moves
/// the camera and the sun, and nothing is ever swapped. The pages say what they want; `step` moves everything towards it.
@MainActor
final class World {
    static let shared = World()

    /// The pages, as places to stand.
    enum Place: Equatable { case welcome, link, wake, done, tonight, alarm, night, morning, sleep, nights, noctis }

    /// Where the camera stands. On the design's page of 402 by 874 points: `x`, `y` is where NOCTIS's middle is and `k` how many
    /// points a centimetre takes there; `hor` the horizon, `pole` the star the sky turns round, `dusk` where the page goes dark,
    /// `clock`, `size` and `seen` the big time. `z` moves along the lake, `big` is the range's size, `away` moves NOCTIS aside.
    private struct Shot {
        var y, k, hor, pole, dusk, clock, size, seen: Double
        var z = 0.0, big = 2.6, away = 0.0, rake = 0.0
    }

    static let far = -42.0, apart = 12.5

    private static func shot(_ place: Place) -> Shot {
        switch place {
        case .welcome: return Shot(y: 372, k: 23, hor: 358, pole: 150, dusk: 590, clock: 157, size: 1, seen: 0)
        case .link: return Shot(y: 236, k: 15.5, hor: 226, pole: 110, dusk: 400, clock: 157, size: 1, seen: 0)
        case .wake, .alarm: return Shot(y: 345, k: 13.5, hor: 340, pole: 157, dusk: 490, clock: 165, size: 1, seen: 1)
        case .done: return Shot(y: 452, k: 21, hor: 436, pole: 157, dusk: 670, clock: 165, size: 1, seen: 1)
        case .tonight: return Shot(y: 462, k: 20, hor: 440, pole: 165, dusk: 690, clock: 165, size: 1, seen: 1)
        case .night: return Shot(y: 640, k: 16, hor: 596, pole: 236, dusk: 900, clock: 430, size: 0.78, seen: 0.62)
        case .morning: return Shot(y: 520, k: 11.2, hor: 470, pole: 150, dusk: 625, clock: 338, size: 1.16, seen: 1, big: 3.3, away: 1.5, rake: 0.5)
        case .sleep: return Shot(y: 400, k: 24, hor: 492, pole: 165, dusk: 560, clock: 165, size: 1, seen: 1, z: far, big: 1, away: -40, rake: 1)
        case .nights: return Shot(y: 500, k: 32, hor: 556, pole: 165, dusk: 730, clock: 165, size: 1, seen: 1, z: far, big: 1, away: -40, rake: 1)
        case .noctis: return Shot(y: 236, k: 15.5, hor: 226, pole: 110, dusk: 400, clock: 157, size: 1, seen: 0)
        }
    }

    // MARK: What moves

    var y = Spring(470), k = Spring(20), hor = Spring(430), z = Spring(0), pole = Spring(157), dusk = Spring(620)
    /// Minutes since midnight this morning; tomorrow at seven is 1860. The tail is where the star trails begin.
    var day = Spring(1274, 26, 10), tail = Spring(1274, 9, 6)
    var clockY = Spring(157), clockSize = Spring(1), clockSeen = Spring(0)
    var house = Spring(1, 9, 6), flash = Spring(0, 60, 10), art = Spring(0, 120, 22), tick = Spring(0, 40, 12)
    var away = Spring(0), big = Spring(2.6), rake = Spring(0), star = Spring(0, 30, 6)
    /// The big time goes faint when it is only an offer, and away when there is nothing to tell.
    var faint = Spring(1)
    /// The weather in the sky, each 0 to 1. One fades into the next.
    private(set) var cover = Spring(0, 5, 4.5), fog = Spring(0, 5, 4.5), rain = Spring(0, 5, 4.5)
    private(set) var snow = Spring(0, 5, 4.5), gloom = Spring(0, 5, 4.5), thunder = Spring(0, 5, 4.5)
    /// The sky is at another hour for a moment, because someone asked for it.
    var visiting = false
    var swayX = Spring(0, 40, 12), swayY = Spring(0, 40, 12), hop = Spring(0, 260, 13)
    var face = FaceLife()
    /// How far the page in front has scrolled, in design points.
    private(set) var scroll = 0.0
    private var scrollLoose = true

    func scrolled(to points: Double) {
        scroll = points
        scrollLoose = false
    }

    private(set) var place = Place.tonight
    private(set) var time = 0.0
    /// Reduce Motion, or a picture is being taken.
    var still = false

    // MARK: The big time

    /// What the clock shows, in minutes. It turns to the next thing like a real one, the short way round.
    var clock = Spring(450, 70, 15)
    /// It shows a length of sleep ("7 h 12 m") rather than a time of day.
    private(set) var showsLength = false
    /// Someone has a finger on it.
    var clockHeld = false

    func show(time minutes: Double, jump: Bool = false) { turnClock(to: minutes, length: false, jump: jump) }
    func show(length minutes: Double, jump: Bool = false) { turnClock(to: minutes, length: true, jump: jump) }

    private func turnClock(to minutes: Double, length: Bool, jump: Bool) {
        let round = length ? 6000.0 : 1440.0, swap = length != showsLength
        showsLength = length
        var to = minutes
        if length {
            // From a time to a length: roll there from near by, not through a whole day.
            if swap { clock.jump(clock.value.truncatingRemainder(dividingBy: 720)) }
        } else {
            to += round * ((clock.value - minutes) / round).rounded()
        }
        if jump || still { clock.jump(to) } else if clock.target != to { clock.target = to }
        stir()
    }

    // MARK: The page it is drawn on

    /// How tall the screen is when it is 402 points across. The design is drawn for 874; a shorter phone squeezes it.
    var pageHeight = 874.0
    var camera = WorldCamera()
    /// A picture of any shape, composed for itself: nothing is squeezed to a phone's height.
    var whole = false
    var fit: Double { whole ? 1 : min(1, pageHeight / 874) }

    // MARK: Turning it

    static let rest = -0.5
    private(set) var angle = rest
    private var spin = 0.0, idle = 0.0, wake = 0.0, held = false

    // MARK: The lake

    private(set) var drops = [SIMD4<Float>](repeating: SIMD4(0, 0, 99, 0), count: 12)
    private var nextDrop = 0

    // MARK: The mountains

    let ranges: Ranges
    /// The moment under a finger along the night, 0 to 1, and how lit it is.
    var mark = Spring(0.5, 300, 32), touch = Spring(0, 160, 24)

    /// Set by the clock view: called after every step.
    var painters: [ObjectIdentifier: (Double) -> Void] = [:]

    init(ranges: Ranges? = nil) {
        self.ranges = ranges ?? Ranges()
        face.feeling = .open
    }

    // MARK: Going somewhere

    private var arrived = false

    func go(_ next: Place) {
        let first = !arrived
        guard next != place || first else { return }
        arrived = true
        let was = place, s = Self.shot(next)
        place = next
        func put(_ spring: inout Spring, _ to: Double) { if first { spring.jump(to) } else { spring.target = to } }
        put(&y, s.y); put(&k, s.k); put(&hor, s.hor); put(&pole, s.pole); put(&dusk, s.dusk); put(&z, next == .nights ? ranges.shelfZ : s.z)
        put(&clockY, s.clock); put(&clockSize, s.size); put(&clockSeen, s.seen)
        put(&away, s.away); put(&big, s.big); put(&rake, s.rake)
        // The page that is leaving lets go of the scene, which settles back by itself.
        scrollLoose = true
        touch.target = 0
        house.target = next == .night ? 0 : 1
        star.target = next == .night ? 1 : 0
        if first { house.jump(house.target); star.jump(star.target) }
        face.feeling = restingFeeling
        day.feel(11, 6.6)
        ranges.visible = next == .nights ? .shelf : .one
        if was == .night && next == .morning { ranges.sink() }
        lively = 3
    }

    /// The face this place has when nothing else is happening.
    private var restingFeeling: FaceLife.Feeling {
        if place == .night { return .asleep }
        if troubled, [.tonight, .noctis, .alarm].contains(place) { return .sad }
        if tracking, place == .tonight { return .asleep }
        if place == .morning { return .happy }
        return evening ? .sleepy : .open
    }

    /// Late: heavier eyelids.
    private var evening: Bool {
        guard place == .tonight || place == .noctis else { return false }
        let m = now.truncatingRemainder(dividingBy: 1440)
        return m > 22 * 60 + 30 || m < 5 * 60
    }

    /// The minutes since midnight that the sky rests at.
    private(set) var now = 1274.0

    /// The places where the sky is the sky of now. Elsewhere it keeps the hour it came with, such as the first sun over a night.
    private var showsNow: Bool { [.tonight, .noctis, .night, .link, .done].contains(place) }

    /// Tells the world what time it is. The sky follows unless something else has it.
    func set(now minutes: Double) {
        if minutes < now - 720 {
            // Past midnight: the same sky a day less, so it goes on forwards and not back through the whole day.
            day.value -= 1440
            day.target -= 1440
            tail.value -= 1440
            tail.target -= 1440
        }
        now = minutes
        if showsNow, !visiting {
            // The seconds between two looks at the clock are too little to see: no need to swing there.
            if day.resting, abs(day.value - minutes) < 1.5 { day.jump(minutes) } else { day.target = minutes }
        }
        if place == .tonight || place == .noctis, face.feeling != restingFeeling { face.feeling = restingFeeling }
    }

    /// Goes somewhere, with the light that belongs there.
    func arrive(_ next: Place) {
        let first = !arrived
        go(next)
        let light: Double
        switch next {
        case .welcome: light = dawnNow + 8
        case .tonight, .noctis, .night, .link, .done: light = now
        case .morning, .sleep: light = dawnNow
        case .nights: light = dawnNow - 22
        case .alarm, .wake: return
        }
        visiting = false
        if first { day.jump(light); tail.jump(light) } else { day.target = light }
    }

    /// The first sun nearest to now: this morning's before noon, tomorrow's after it.
    var dawnNow: Double { now < 720 ? dawn - 1440 : dawn }

    /// The sky at a wake time: the coming morning's.
    func visit(_ minutes: Int) {
        visiting = true
        day.feel(20, 9)
        day.target = Double(minutes) > now ? Double(minutes) : Double(minutes) + 1440
    }

    func comeBack() {
        guard visiting else { return }
        visiting = false
        day.feel(9, 6)
        day.target = now
    }

    /// NOCTIS can't be reached: its face says so, at once.
    var troubled = false {
        didSet {
            guard troubled != oldValue, [.tonight, .noctis, .alarm].contains(place) else { return }
            face.feeling = restingFeeling
            stir()
        }
    }

    /// A night is being tracked: on Tonight, NOCTIS sleeps too.
    var tracking = false {
        didSet {
            guard tracking != oldValue, place == .tonight else { return }
            face.feeling = restingFeeling
            stir()
        }
    }

    // MARK: The weather

    /// What the sky is doing outside. Nil, before a forecast has come, is a clear sky.
    func weather(_ condition: SkyCondition?) {
        var want = (cover: 0.0, fog: 0.0, rain: 0.0, snow: 0.0, gloom: 0.0, thunder: 0.0)
        switch condition ?? .clear {
        case .clear: break
        case .partlyCloudy: want.cover = 0.4
        case .cloudy: want.cover = 0.88; want.gloom = 0.2
        case .fog: want.cover = 0.3; want.fog = 1
        case .rain: want.cover = 0.92; want.rain = 0.85; want.gloom = 0.45
        case .storm: want.cover = 1; want.rain = 1; want.gloom = 1; want.thunder = 1
        case .snow: want.cover = 0.75; want.snow = 1
        }
        let jump = still || !arrived
        var changed = false
        func put(_ spring: inout Spring, _ to: Double) {
            guard spring.target != to else { return }
            changed = true
            if jump { spring.jump(to) } else { spring.target = to }
        }
        put(&cover, want.cover); put(&fog, want.fog); put(&rain, want.rain); put(&snow, want.snow)
        put(&gloom, want.gloom); put(&thunder, want.thunder)
        if changed { stir(3) }
    }

    private var nextRaindrop = 0.0

    /// Rain rings the lake, gently. It doesn't wake the screen to full speed, and stands still with everything else.
    private func rainOnWater(_ dt: Double) {
        guard !still, rain.value > 0.3, place != .sleep, place != .nights else { return }
        nextRaindrop -= dt
        guard nextRaindrop <= 0 else { return }
        nextRaindrop = place == .night ? 0.7 : 0.32
        drops[nextDrop] = SIMD4(Float(away.value + .random(in: -20...20)), Float(z.value + .random(in: -14...36)), 0,
                                Float(0.12 * rain.value))
        nextDrop = (nextDrop + 1) % drops.count
    }

    /// Tomorrow's first sun, just over the horizon: the light of the morning and of the Sleep page.
    var dawn: Double {
        guard !heights.isEmpty else { return 1440 + 404 }
        for i in 144..<(heights.count - 1) where heights[i] < 2.4 && heights[i + 1] >= 2.4 {
            return (Double(i) + (2.4 - heights[i]) / (heights[i + 1] - heights[i])) * 10
        }
        return 1440 + 404
    }

    /// Whether a point of the page is on NOCTIS, and where on it: -1 to 1 each way from its middle, y up.
    func spot(x px: Double, y py: Double) -> (x: Double, y: Double, on: Bool) {
        let k = camera.k, dx = (px - 201 - away.value * k) / (5.4 * k), dy = (y.value * fit - scroll - py) / (5.6 * k)
        return (dx, dy, dx * dx + dy * dy <= 1)
    }

    // MARK: Touch

    func drop(_ x: Double, _ z: Double, _ strength: Double = 1) {
        drops[nextDrop] = SIMD4(Float(x), Float(z), 0, Float(strength))
        nextDrop = (nextDrop + 1) % drops.count
        lively = max(lively, 5)
    }

    func hold() {
        held = true
        spin = 0
        lively = 3
    }

    /// A finger turns it, like something on a turntable. True when it passes a notch.
    @discardableResult
    func turn(by points: Double, dt: Double) -> Bool {
        let before = (angle / 0.26).rounded()
        let d = points / 150
        angle += d
        spin = mix(spin, d / max(dt, 0.004), 0.35)
        lively = 3
        let passed = (angle / 0.26).rounded() != before
        if passed { drop(away.value, 1, 0.18) }
        return passed
    }

    func letGo(stopped: Bool) {
        held = false
        idle = 0
        if stopped { spin = 0 }
    }

    /// A tap on NOCTIS: it answers, hops, and the water feels it.
    @discardableResult
    func poke() -> FaceLife.Temper {
        let temper = face.poke()
        flash.velocity = 9
        jump(temper == .giggle ? 1 : 0.6)
        return temper
    }

    /// A small hop out of the water.
    func jump(_ strength: Double = 1) {
        guard !still else { return }
        hop.velocity += 9 * strength
        airborne = true
        lively = 3
    }

    private var airborne = false

    /// The alarm is set: NOCTIS shows the time and draws a tick under it.
    func showAlarm(_ words: String) {
        alarmWords = words
        artToken += 1
        let token = artToken
        tick.jump(0)
        art.target = 1
        lively = 5
        func at(_ seconds: Double, _ run: @escaping @MainActor (World) -> Void) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                guard let self, self.artToken == token else { return }
                run(self)
            }
        }
        at(0.55) { $0.tick.target = 1 }
        at(0.9) { w in
            w.flash.velocity = 9
            w.jump(0.8)
            Haptics.success()
        }
        at(3.2) { w in
            w.art.target = 0
            w.face.act(.proud)
        }
    }

    private var artToken = 0
    /// The time on NOCTIS's screen while it shows an alarm.
    private(set) var alarmWords = ""

    // MARK: Time passing

    /// How long yet to draw at full speed.
    private(set) var lively = 3.0
    var busy: Bool {
        lively > 0 || held || !k.resting || !hor.resting || !clockY.resting || !clock.resting || !day.resting
            || !house.resting || !faint.resting || !touch.resting
    }
    /// Nothing needs more than a few frames a second: the clock beside a sleeper, or a phone that saves its battery.
    var drowsy: Bool { !busy && (place == .night || ProcessInfo.processInfo.isLowPowerModeEnabled) }

    func stir(_ seconds: Double = 1.5) { lively = max(lively, seconds) }

    func step(_ dt: Double) {
        // Standing still, the water and the stars stop as well.
        if !still { time += dt }
        lively = max(0, lively - dt)
        let s = still
        if scrollLoose, scroll != 0 {
            scroll = s || abs(scroll) < 0.3 ? 0 : scroll * exp(-dt * 8)
            lively = max(lively, 0.3)
        }
        y.step(dt, still: s); k.step(dt, still: s); hor.step(dt, still: s); z.step(dt, still: s); pole.step(dt, still: s)
        dusk.step(dt, still: s); day.step(dt, still: s); clockY.step(dt, still: s); clockSize.step(dt, still: s)
        clockSeen.step(dt, still: s); clock.step(dt, still: s); house.step(dt, still: s); flash.step(dt, still: s); art.step(dt, still: s); tick.step(dt, still: s)
        away.step(dt, still: s); big.step(dt, still: s); rake.step(dt, still: s); star.step(dt, still: s)
        faint.step(dt, still: s); mark.step(dt, still: s); touch.step(dt, still: s)
        if place != .night { tail.target = day.target }
        tail.step(dt, still: s)
        cover.step(dt, still: s); fog.step(dt, still: s); rain.step(dt, still: s); snow.step(dt, still: s)
        gloom.step(dt, still: s); thunder.step(dt, still: s)
        rainOnWater(dt)

        let tilt = s ? (x: 0, y: 0) : MotionSource.shared.vector
        swayX.target = tilt.x * 0.11
        swayY.target = tilt.y * 0.024
        swayX.step(dt, still: s); swayY.step(dt, still: s)
        for i in drops.indices where drops[i].z < 99 { drops[i].z = drops[i].z > 12 ? 99 : drops[i].z + Float(dt) }

        face.step(dt, still: s)
        let before = hop.value
        hop.step(dt, still: s)
        if airborne, before > 0, hop.value <= 0 {
            airborne = false
            drop(away.value, 1.5, 1.3)
            Haptics.land()
        }

        if !held {
            spin *= exp(-dt * 2.3)
            angle += spin * dt
            idle += dt
            if idle > 1.8, abs(spin) < 0.25 {
                let home = atan2(sin(Self.rest - angle), cos(Self.rest - angle))
                angle += home * (1 - exp(-dt * 1.9))
            }
        }
        wake -= dt
        if abs(spin) > 1.5, wake < 0 {
            wake = 0.16
            drop(away.value, 1, min(0.5, abs(spin) * 0.05))
        }
        ranges.step(dt, world: self)
        for paint in painters.values { paint(dt) }
    }

    /// Where the device faces, with the little it turns after its eyes.
    var facing: Double { angle + swayX.value + face.turn.value }

    // MARK: The sun

    /// The sun's real height through two days, every ten minutes from midnight this morning, once a place is known.
    private var heights: [Double] = []

    func follow(latitude: Double?, longitude: Double?, midnight: Date) {
        guard let latitude, let longitude else { heights = []; return }
        heights = (0...288).map { i in
            Sky.look(at: midnight.addingTimeInterval(Double(i) * 600), weather: nil, lat: latitude, lon: longitude).sunElevation
        }
    }

    /// The sun's height at a minute, and the minute of the design's own day (sunrise at half past six) with the same light.
    func sun(at given: Double) -> (height: Double, minute: Double) {
        var minute = given
        while minute < 0 { minute += 1440 }
        while minute > 2875 { minute -= 1440 }
        let m = minute.truncatingRemainder(dividingBy: 1440), plain = m < 0 ? m + 1440 : m
        guard !heights.isEmpty else { return (40 * sin((plain - 390) / 1440 * 2 * .pi), plain) }
        func height(_ t: Double) -> Double {
            let f = clamp(t / 10, 0, Double(heights.count) - 1.001), i = Int(f)
            return mix(heights[i], heights[i + 1], f - Double(i))
        }
        let t = minute
        let h = height(t), rising = height(t + 5) > height(t - 5)
        let part = asin(clamp(h, -40, 40) / 40) * 1440 / (2 * .pi)
        let same = rising ? 390 + part : 1110 - part
        return (h, same < 0 ? same + 1440 : same.truncatingRemainder(dividingBy: 1440))
    }
}
