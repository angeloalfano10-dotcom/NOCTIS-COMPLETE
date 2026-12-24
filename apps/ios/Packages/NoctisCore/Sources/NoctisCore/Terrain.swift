import Foundation

/// A night as ground. Read left to right from bed to waking: deep sleep is the high snow, REM catches the dawn, waking is a pass
/// between peaks, a loud moment is a crag, and time NOCTIS missed is low bare ground. Pure sums, no drawing. `Tools/preview/terrain.js` does the same.
public struct Terrain: Sendable {
    /// Nine numbers a corner: position, normal, then how snowy, how much dawn, and how much sky it sees.
    public var vertices: [Float]
    public var indices: [UInt32]
    public var cols: Int
    public var rows: Int
    /// How loud the room was along the night, 0 to 1, one entry for each column.
    public var loud: [Float]

    public static let stride = 9
    public static let length: Float = 14.75, depth: Float = 10
    /// The Alps around it: the same every night, lower than any deep sleep, so the night's own summits stand out.
    public static let alpsWidth: Float = 76, alpsDepth: Float = 40, alpsCols = 860, alpsRows = 340

    // MARK: Noise

    private static func hash(_ x: Int, _ y: Int) -> UInt32 {
        var h = UInt32(truncatingIfNeeded: x) &* 374_761_393 &+ UInt32(truncatingIfNeeded: y) &* 668_265_263
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return h ^ (h >> 16)
    }

    private static func slope(_ i: Int, _ j: Int, _ x: Float, _ y: Float) -> Float {
        let d: Float = 0.7071
        switch hash(i, j) >> 29 {
        case 0: return x
        case 1: return -x
        case 2: return y
        case 3: return -y
        case 4: return d * (x + y)
        case 5: return d * (y - x)
        case 6: return d * (x - y)
        default: return -d * (x + y)
        }
    }

    /// Gradient noise: no lattice of bumps, so ridges run instead of dotting.
    private static func noise(_ x: Float, _ y: Float) -> Float {
        let fx = x.rounded(.down), fy = y.rounded(.down), i = Int(fx), j = Int(fy), f = x - fx, g = y - fy
        let u = f * f * f * (f * (f * 6 - 15) + 10), v = g * g * g * (g * (g * 6 - 15) + 10)
        let a = slope(i, j, f, g), b = slope(i + 1, j, f - 1, g)
        let c = slope(i, j + 1, f, g - 1), d = slope(i + 1, j + 1, f - 1, g - 1)
        let across: Float = (b - a) * u + (c - a) * v
        return 0.5 + 0.75 * (a + across + (a - b - c + d) * u * v)
    }

    private static func ridged(_ x0: Float, _ y0: Float, _ octaves: Int) -> Float {
        var x = x0, y = y0, sum: Float = 0, size: Float = 0.56, weight: Float = 1
        for _ in 0..<octaves {
            var r = 1 - abs(2 * noise(x, y) - 1)
            r = r * r * weight
            weight = min(1, max(0, r * 1.5))
            sum += r * size
            size *= 0.44
            (x, y) = (x * 1.6 - y * 1.2 + 7.3, x * 1.2 + y * 1.6 + 3.1)
        }
        return sum
    }

    private static func ease(_ v: Float) -> Float {
        let t = min(1, max(0, v))
        return t * t * (3 - 2 * t)
    }

    private static func smooth(_ a: [Float], _ w: Int) -> [Float] {
        a.indices.map { i in
            var s: Float = 0, n: Float = 0
            for j in max(0, i - w)...min(a.count - 1, i + w) {
                let k = Float(w + 1 - abs(i - j))
                s += a[j] * k
                n += k
            }
            return s / n
        }
    }

    // MARK: Weather

    /// Rain. Each drop runs downhill, cuts where it is fast and drops what it carries where it slows.
    private static func erode(_ H: UnsafeMutablePointer<Float>, _ w: Int, _ h: Int, drops: Int, seed: Int) {
        var brush: [(offset: Int, weight: Float)] = []
        for y in -2...2 {
            for x in -2...2 {
                let q = 1 - Float(x * x + y * y).squareRoot() / 3
                if q > 0 { brush.append((y * w + x, q)) }
            }
        }
        let sum = brush.reduce(0) { $0 + $1.weight }
        for i in brush.indices { brush[i].weight /= sum }
        var state = UInt32(truncatingIfNeeded: seed * 7919) | 1
        func random() -> Float {
            state = state &* 48271 &+ 11
            return Float(Double(state) / 4_294_967_296)
        }
        let maxX = Float(w - 4), maxY = Float(h - 4)
        for _ in 0..<drops {
            var x = 3 + random() * Float(w - 7), y = 3 + random() * Float(h - 7)
            var dx: Float = 0, dy: Float = 0, speed: Float = 1, water: Float = 1, mud: Float = 0
            for _ in 0..<32 {
                let i = Int(x), j = Int(y), u = x - Float(i), v = y - Float(j), o = j * w + i
                let a = H[o], b = H[o + 1], c = H[o + w], d = H[o + w + 1]
                let here = (a * (1 - u) + b * u) * (1 - v) + (c * (1 - u) + d * u) * v
                dx = dx * 0.08 - ((b - a) * (1 - v) + (d - c) * v) * 0.92
                dy = dy * 0.08 - ((c - a) * (1 - u) + (d - b) * u) * 0.92
                let l = (dx * dx + dy * dy).squareRoot()
                if l < 1e-7 { break }
                dx /= l
                dy /= l
                x += dx
                y += dy
                if !(x >= 3 && y >= 3 && x <= maxX && y <= maxY) { break }
                let I = Int(x), J = Int(y), U = x - Float(I), V = y - Float(J), O = J * w + I
                let there = (H[O] * (1 - U) + H[O + 1] * U) * (1 - V) + (H[O + w] * (1 - U) + H[O + w + 1] * U) * V
                let fall = there - here, cap = max(-fall * speed * water * 4, 0.002)
                if mud > cap || fall > 0 {
                    let q = fall > 0 ? min(fall, mud) : (mud - cap) * 0.3
                    mud -= q
                    H[o] += q * (1 - u) * (1 - v)
                    H[o + 1] += q * u * (1 - v)
                    H[o + w] += q * (1 - u) * v
                    H[o + w + 1] += q * u * v
                } else {
                    let q = min((cap - mud) * 0.3, -fall)
                    for b in brush { H[o + b.offset] -= q * b.weight }
                    mud += q
                }
                speed = max(0.05, speed * speed - fall * 4).squareRoot()
                water *= 0.985
            }
        }
    }

    /// Scree. Nothing stands steeper than rock can, so no needles.
    private static func settle(_ H: UnsafeMutablePointer<Float>, _ w: Int, _ h: Int, steep: Float, passes: Int) {
        for _ in 0..<passes {
            for j in 1..<(h - 1) {
                for i in 1..<(w - 1) {
                    let o = j * w + i, here = H[o]
                    var low = o, drop: Float = 0
                    if here - H[o - 1] > drop { drop = here - H[o - 1]; low = o - 1 }
                    if here - H[o + 1] > drop { drop = here - H[o + 1]; low = o + 1 }
                    if here - H[o - w] > drop { drop = here - H[o - w]; low = o - w }
                    if here - H[o + w] > drop { drop = here - H[o + w]; low = o + w }
                    if drop > steep {
                        let q = (drop - steep) * 0.5
                        H[o] -= q
                        H[low] += q
                    }
                }
            }
        }
    }

    private static func weather(_ heights: inout [Float], _ cols: Int, _ rows: Int, dx: Float, seed: Int) {
        let count = heights.count
        heights.withUnsafeMutableBufferPointer { buffer in
            let H = buffer.baseAddress!
            settle(H, cols, rows, steep: 1.25 * dx, passes: 10)
            for i in 0..<count { H[i] /= dx * 40 }
            erode(H, cols, rows, drops: cols * rows / 2, seed: seed)
            for i in 0..<count { H[i] = max(0, H[i] * dx * 40) }
            settle(H, cols, rows, steep: 1.5 * dx, passes: 3)
        }
    }

    // MARK: Making it

    /// The ground of one night. Some work: call it away from the main thread.
    public static func night(stages: [SleepStage?], slots: [SleepStages.Slot?], seed: Int = 1, cols: Int = 400, rows: Int = 220,
                             octaves: Int = 6) -> Terrain {
        precondition(cols >= 16 && rows >= 16)
        let n = stages.count
        func at(_ i: Int) -> Int { min(max(n - 1, 0), i * n / cols) }
        // Nil where nothing was recorded: that is not calm sleep, so nothing stands there.
        let column: [SleepStage?] = (0..<cols).map { n == 0 ? .awake : stages[at($0)] }
        let heard: [Float] = (0..<cols).map { i in
            guard n > 0 else { return 0 }
            var m = 0.0
            for j in at(i)..<max(at(i) + 1, min(n, (i + 1) * n / cols)) where j < slots.count {
                if let s = slots[j] { m = max(m, min(1, Double(s.bursts) / 7 + max(0, s.level - 7) / 22)) }
            }
            return Float(max(0, m - 0.42) / 0.58)
        }
        let loud = smooth(heard, max(1, cols / 80)).map { min(1, $0 * 1.7) }
        let rise = smooth(column.map { s -> Float in
            switch s {
            case .awake: return 0.3
            case .rem: return 0.58
            case .light: return 0.5
            case .deep: return 1
            case nil: return 0.08
            }
        }, cols / 13)
        let snow = smooth(column.map { $0 == .deep ? 1 : 0 }, cols / 26)
        let dawn = smooth(column.map { $0 == .rem ? 1 : 0 }, cols / 34)

        let k = Float(seed) * 17.31, dx = length / Float(cols - 1), dz = depth / Float(rows - 1)
        var H = [Float](repeating: 0, count: cols * rows)
        for j in 0..<rows {
            let z = Float(j) * dz
            let shore = Float(min(j, rows - 1 - j)) / Float(rows)
            let ragged = 0.05 + 0.05 * noise(z * 0.9 + k, 9.1)
            for i in 0..<cols {
                let u = Float(i) / Float(cols - 1), x = u * length
                let wx = x + 1.4 * (noise(x * 0.55 + k, z * 0.55) - 0.5)
                let wz = z + 1.4 * (noise(x * 0.55, z * 0.55 + k) - 0.5)
                let spine = depth * (0.42 + 0.16 * (noise(x * 0.3 + k, 3.7) * 2 - 1))
                let away = abs(wz - spine) / (depth * (z < spine ? 0.4 : 0.56))
                let foot = max(0, 1 - away) * ease(shore / 0.1)
                let end = ease(u / ragged) * ease((1 - u) / ragged)
                let r = ridged(wx * 0.44 + k, wz * 0.44 + k * 0.37, octaves)
                let r2 = ridged(wx * 1.05 + k, wz * 1.05, 4)
                let body = pow(foot, 1.35) * (0.34 + 0.72 * r + 0.16 * r2) + 0.2 * foot * r
                let crag = 0.2 * loud[i] * pow(foot, 2.6) * (0.3 + 1.2 * r2)
                H[j * cols + i] = 6 * end * (rise[i] * body + crag)
            }
        }
        weather(&H, cols, rows, dx: dx, seed: seed)
        return mesh(H, cols, rows, width: length, depth: depth, loud: loud) { (snow[$0], dawn[$0]) }
    }

    /// The Alps from the heights kept in the app (`alps.bin`: heights times 8192, two bytes each, lowest first). Nil when damaged.
    public static func alps(_ data: Data) -> Terrain? {
        guard data.count == alpsCols * alpsRows * 2 else { return nil }
        let bytes = [UInt8](data)
        let H = (0..<(alpsCols * alpsRows)).map { Float(UInt16(bytes[$0 * 2]) | UInt16(bytes[$0 * 2 + 1]) << 8) / 8192 }
        return mesh(H, alpsCols, alpsRows, width: alpsWidth, depth: alpsDepth, loud: []) { _ in (0.45, 0) }
    }

    private static func mesh(_ H: [Float], _ cols: Int, _ rows: Int, width: Float, depth: Float, loud: [Float],
                             tint: (Int) -> (Float, Float)) -> Terrain {
        let dx = width / Float(cols - 1), dz = depth / Float(rows - 1)
        let around: [(Int, Int)] = [(1, 0), (-1, 0), (0, 1), (0, -1), (1, 1), (-1, 1), (1, -1), (-1, -1)]
        var vertices = [Float](repeating: 0, count: H.count * stride)
        var indices = [UInt32](repeating: 0, count: (cols - 1) * (rows - 1) * 6)
        H.withUnsafeBufferPointer { H in
            var o = 0
            for j in 0..<rows {
                for i in 0..<cols {
                    let a = j * cols + i, h = H[a]
                    let sx = (H[a + (i < cols - 1 ? 1 : 0)] - H[a - (i > 0 ? 1 : 0)]) / (2 * dx)
                    let sz = (H[a + (j < rows - 1 ? cols : 0)] - H[a - (j > 0 ? cols : 0)]) / (2 * dz)
                    let l = 1 / (sx * sx + 1 + sz * sz).squareRoot()
                    // How much sky this point sees.
                    var sun: Float = 0
                    for (x, y) in around {
                        var top: Float = 0
                        for s in [3, 8, 18] {
                            let reach = x != 0 && y != 0 ? s * 7 / 10 : s
                            let I = i + x * reach, J = j + y * reach
                            if I >= 0, J >= 0, I < cols, J < rows { top = max(top, (H[J * cols + I] - h) / (Float(s) * dx)) }
                        }
                        sun += 1 - top / (1 + top * top).squareRoot()
                    }
                    let (snow, dawn) = tint(i), v = a * stride
                    vertices[v] = Float(i) * dx - width / 2
                    vertices[v + 1] = h - 0.1
                    vertices[v + 2] = Float(j) * dz - depth / 2
                    vertices[v + 3] = -sx * l
                    vertices[v + 4] = l
                    vertices[v + 5] = -sz * l
                    vertices[v + 6] = snow
                    vertices[v + 7] = dawn
                    vertices[v + 8] = sun / 8
                    if i > 0, j > 0 {
                        for c in [a - cols - 1, a - 1, a - cols, a - cols, a - 1, a] {
                            indices[o] = UInt32(c)
                            o += 1
                        }
                    }
                }
            }
        }
        return Terrain(vertices: vertices, indices: indices, cols: cols, rows: rows, loud: loud)
    }

    // MARK: Printing it

    /// The range as a solid a 3D printer takes: binary STL, millimetres, Z up, on a 3 mm base.
    public func stl() -> Data {
        typealias P = SIMD3<Float>
        func point(_ i: Int, _ j: Int, _ top: Bool) -> P {
            let a = (j * cols + i) * Self.stride
            return P(vertices[a] * 10, -vertices[a + 2] * 10, top ? (vertices[a + 1] + 0.1) * 10 + 3 : 0)
        }
        let triangles = 4 * (cols - 1) * (rows - 1) + 4 * (cols - 1) + 4 * (rows - 1)
        var out = Data(count: 80)
        out.reserveCapacity(84 + triangles * 50)
        withUnsafeBytes(of: UInt32(triangles).littleEndian) { out.append(contentsOf: $0) }
        func face(_ a: P, _ b: P, _ c: P) {
            let e = b - a, f = c - a
            var n = P(e.y * f.z - e.z * f.y, e.z * f.x - e.x * f.z, e.x * f.y - e.y * f.x)
            let l = (n.x * n.x + n.y * n.y + n.z * n.z).squareRoot()
            if l > 0 { n /= l }
            for p in [n, a, b, c] {
                for v in [p.x, p.y, p.z] { withUnsafeBytes(of: v.bitPattern.littleEndian) { out.append(contentsOf: $0) } }
            }
            out.append(contentsOf: [0, 0])
        }
        func quad(_ a: P, _ b: P, _ c: P, _ d: P) {
            face(a, b, c)
            face(a, c, d)
        }
        for j in 1..<rows {
            for i in 1..<cols {
                quad(point(i - 1, j - 1, true), point(i - 1, j, true), point(i, j, true), point(i, j - 1, true))
                quad(point(i, j - 1, false), point(i, j, false), point(i - 1, j, false), point(i - 1, j - 1, false))
            }
        }
        let r = rows - 1, c = cols - 1
        for i in 1..<cols {
            quad(point(i - 1, 0, false), point(i - 1, 0, true), point(i, 0, true), point(i, 0, false))
            quad(point(i, r, false), point(i, r, true), point(i - 1, r, true), point(i - 1, r, false))
        }
        for j in 1..<rows {
            quad(point(0, j, false), point(0, j, true), point(0, j - 1, true), point(0, j - 1, false))
            quad(point(c, j - 1, false), point(c, j - 1, true), point(c, j, true), point(c, j, false))
        }
        return out
    }
}
