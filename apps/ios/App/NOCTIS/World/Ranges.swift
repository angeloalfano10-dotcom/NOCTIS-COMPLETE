import Foundation
import Metal
import NoctisCore

/// A night's mountains on the graphics chip.
final class RangeMesh {
    let vertices: MTLBuffer
    let indices: MTLBuffer
    let count: Int
    /// The same ground with a quarter of the triangles, for the lake's mirror and for shadows.
    let coarse: MTLBuffer
    let coarseCount: Int
    let loud: [Float]
    /// How far out of the lake it has come on the shelf.
    var up = 0.0

    init?(_ terrain: Terrain, device: MTLDevice) {
        guard let v = device.makeBuffer(bytes: terrain.vertices, length: terrain.vertices.count * 4, options: .storageModeShared),
              let i = device.makeBuffer(bytes: terrain.indices, length: terrain.indices.count * 4, options: .storageModeShared) else { return nil }
        var few: [UInt32] = []
        let cols = terrain.cols, rows = terrain.rows
        few.reserveCapacity((cols / 2) * (rows / 2) * 6)
        for r in stride(from: 0, to: rows - 2, by: 2) {
            for c in stride(from: 0, to: cols - 2, by: 2) {
                let a = UInt32(r * cols + c), b = a + 2, d = a + UInt32(2 * cols), e = d + 2
                few += [a, d, b, b, d, e]
            }
        }
        guard let q = device.makeBuffer(bytes: few, length: few.count * 4, options: .storageModeShared) else { return nil }
        coarse = q
        coarseCount = few.count
        vertices = v
        indices = i
        count = terrain.indices.count
        loud = terrain.loud
    }
}

/// The ranges: the Alps that are always there, the night on the horizon, and every night one behind the other. They are made
/// away from the screen, so nothing ever stutters.
@MainActor
final class Ranges {
    enum Shown { case one, shelf }

    let device = MTLCreateSystemDefaultDevice()
    var visible = Shown.one { didSet { if visible != oldValue { landed = false } } }

    private(set) var alps: RangeMesh?
    private(set) var alpsUp = 0.0
    private(set) var one: RangeMesh?
    /// The night on the horizon.
    private(set) var shown: UUID?
    var rise = Spring(0, 5, 5), hot = Spring(0, 20, 9)

    private(set) var nights: [ReadNight] = []
    private(set) var shelf: [UUID: RangeMesh] = [:]
    private var making: Set<UUID> = []
    private var full: [UUID: RangeMesh] = [:]
    private var order: [UUID] = []
    private var asked = 0
    private var felt = 99
    private var onRisen: (() -> Void)?

    init() {
        guard let device else { return }
        Task.detached(priority: .userInitiated) {
            guard let url = Bundle.main.url(forResource: "alps", withExtension: "bin"), let data = try? Data(contentsOf: url),
                  let terrain = Terrain.alps(data), let mesh = RangeMesh(terrain, device: device) else { return }
            await MainActor.run { self.alps = mesh }
        }
    }

    func set(_ nights: [ReadNight]) {
        self.nights = nights
        let known = Set(nights.map(\.id))
        shelf = shelf.filter { known.contains($0.key) }
        full = full.filter { known.contains($0.key) }
        glide = min(glide, Double(max(0, nights.count - 1)))
        if let shown, !known.contains(shown) { self.shown = nil; one = nil }
    }

    private nonisolated static func make(_ night: ReadNight, seed: Int, cols: Int, rows: Int, device: MTLDevice) async -> RangeMesh? {
        await Task.detached(priority: .userInitiated) {
            RangeMesh(Terrain.night(stages: night.estimate.stages, slots: night.slots, seed: seed, cols: cols, rows: rows), device: device)
        }.value
    }

    private func seed(_ night: ReadNight) -> Int { Int(night.night.start.timeIntervalSince1970 / 86400) % 97 + 1 }

    /// For pictures: the same Alps as `other`, with nothing made twice.
    init(like other: Ranges) {
        alps = other.alps
        alpsUp = 1
    }

    /// For pictures: this night, all the way up.
    func stand(_ mesh: RangeMesh?) {
        one = mesh
        rise.jump(1)
        hot.jump(0)
    }

    func mesh(_ night: ReadNight) async -> RangeMesh? {
        if let known = full[night.id] { return known }
        guard let device, let made = await Self.make(night, seed: seed(night), cols: 400, rows: 220, device: device) else { return nil }
        full[night.id] = made
        order.append(night.id)
        if order.count > 6 {
            let old = order.removeFirst()
            if old != shown { full[old] = nil }
        }
        return made
    }

    /// Under the water at once, before it comes up slowly in the morning.
    func sink() {
        rise.jump(0)
        felt = 99
    }

    /// A night comes up out of the lake from bed to morning, and plays itself into the hand as it does. The one before goes
    /// under first. `risen` is called when it is nearly there.
    func grow(_ night: ReadNight, slowly: Bool = false, still: Bool = false, risen: (() -> Void)? = nil) {
        if shown == night.id, rise.value > 0.5, !slowly { risen?(); return }
        asked += 1
        let me = asked, swap = !slowly && one != nil && rise.value > 0.2
        onRisen = nil
        shown = night.id
        if swap {
            felt = 99
            rise.feel(60, 15)
            rise.target = 0
            hot.target = 1
        }
        Task {
            async let made = mesh(night)
            if swap, !still { try? await Task.sleep(for: .milliseconds(430)) }
            let ready = await made
            guard me == asked else { return }
            one = ready
            rise.jump(0)
            rise.target = 1.02
            if slowly { rise.feel(3.6, 3.9) } else { rise.feel(16, 8) }
            hot.jump(1)
            felt = 0
            onRisen = risen
            if ready == nil || still { onRisen = nil; risen?() }
        }
    }

    /// Nothing recorded: only the Alps.
    func clear() {
        asked += 1
        one = nil
        shown = nil
    }

    // MARK: Every night, one behind the other

    /// The place along the nights, 0 the oldest.
    private(set) var glide = 0.0
    private var glideSpeed = 0.0
    private var gliding = false
    private var landed = false
    /// Called when another night comes to the front.
    var onFront: ((Int) -> Void)?
    private(set) var front = 0

    func open(at index: Int) {
        front = index
        glide = Double(index)
        glideSpeed = 0
    }

    func hold() { gliding = true; glideSpeed = 0 }

    func drag(by nights: Double, dt: Double) {
        let over = glide < 0 || glide > Double(self.nights.count - 1)
        glide += nights * (over ? 0.35 : 1)
        glideSpeed = mix(glideSpeed, nights / max(dt, 0.004), 0.35)
    }

    func letGo(stopped: Bool) {
        gliding = false
        if stopped { glideSpeed = 0 }
    }

    /// One night on, for VoiceOver.
    func nudge(_ by: Int) {
        glide = clamp(Double(front + by), 0, Double(max(0, nights.count - 1)))
        glideSpeed = 0
    }

    private func z(_ index: Double) -> Double { World.far - (Double(max(0, nights.count - 1)) - index) * World.apart }
    var shelfZ: Double { z(glide) }

    struct Item {
        var mesh: RangeMesh
        var z: Double
        var scale: Double
        var height: Double
        var grow: Double
    }

    /// The nights in sight on the shelf.
    var shelfItems: [Item] {
        nights.enumerated().compactMap { i, night in
            guard let mesh = shelf[night.id] else { return nil }
            let behind = glide - Double(i), s = clamp(1 + behind * 1.6, 0, 1) * mesh.up
            guard s > 0.01, behind < 9 else { return nil }
            return Item(mesh: mesh, z: z(Double(i)), scale: 1, height: max(0.01, s * s * (3 - 2 * s)), grow: 1)
        }
    }

    private func fillShelf() {
        guard let device, making.count < 3 else { return }
        let next = nights.indices.filter { shelf[nights[$0].id] == nil && !making.contains(nights[$0].id) && abs(Double($0) - glide) < 10 }
            .min { abs(Double($0) - glide) < abs(Double($1) - glide) }
        guard let next else { return }
        let night = nights[next]
        making.insert(night.id)
        Task {
            let made = await Self.make(night, seed: seed(night), cols: 240, rows: 130, device: device)
            making.remove(night.id)
            shelf[night.id] = made
        }
    }

    // MARK: Time passing

    func step(_ dt: Double, world: World) {
        let still = world.still
        rise.step(dt, still: still)
        hot.step(dt, still: still)
        if alps != nil { alpsUp = still ? 1 : min(1, alpsUp + dt * 0.7) }
        feel(world)
        guard visible == .shelf, !nights.isEmpty else { return }
        world.stir(0.5)
        if !gliding {
            glide += glideSpeed * dt
            glideSpeed *= exp(-dt * 3.2)
            let last = Double(nights.count - 1), stop = clamp(glide.rounded(), 0, last)
            if abs(glideSpeed) < 1.6 || glide < 0 || glide > last {
                glide += (stop - glide) * (1 - exp(-dt * 10))
                glideSpeed *= 0.86
            }
        }
        let now = Int(clamp(glide.rounded(), 0, Double(nights.count - 1)))
        if now != front {
            world.drop(0, z(Double(max(now, front))) + 4, 1.2)
            front = now
            Haptics.land()
            onFront?(now)
        }
        if landed { world.z.jump(shelfZ) } else {
            world.z.target = shelfZ
            landed = abs(world.z.value - shelfZ) < 0.3
        }
        fillShelf()
        for mesh in shelf.values { mesh.up = still ? 1 : min(1, mesh.up + dt * 1.4) }
    }

    private func loud(_ v: Double) -> Double {
        guard let l = one?.loud, !l.isEmpty else { return 0 }
        return Double(l[min(l.count - 1, max(0, Int(v * Double(l.count))))])
    }

    /// The night, felt as it rises: quiet is a brush, a loud moment is a knock.
    private func feel(_ world: World) {
        guard felt < 40 else { return }
        world.stir(0.5)
        let n = Int(clamp(rise.value, 0, 1) * 40)
        guard n > felt else { return }
        let size = world.big.value
        for j in felt..<n where j % 5 == 0 {
            world.drop((Double(j) / 40 - 0.5) * Double(Terrain.length) * size, World.far + Double(Terrain.depth) / 2 * size, 0.55 * size.squareRoot())
        }
        felt = n
        if world.place == .morning || world.place == .sleep, n % 2 == 0 { Haptics.room(0.05 + loud(rise.value) * 0.9) }
        if n >= 18, let run = onRisen { onRisen = nil; run() }
        if n >= 40 { hot.target = 0 }
    }
}
