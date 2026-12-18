import SceneKit
import UIKit
import NoctisCore

// The things NOCTIS wears and keeps next to it through the year (a Santa hat in December, a pumpkin at Halloween...), the steam
// it lets off when it has been poked too often, and the pictures its screen shows when an alarm is set. All in the case's own
// centimetres: base on y = 0, face towards +z, 9.1 cm wide and 9.19 cm tall.

// MARK: - Meshes

/// A smooth surface from a function of two parameters, u (0...1, around) and v (0...1, along), with normals worked out from
/// the surface itself and turned to face away from `inside(u, v)`.
enum Mesh {
    static func surface(u uCount: Int, v vCount: Int, wrapU: Bool = true,
                        point: (Float, Float) -> SIMD3<Float>,
                        inside: (Float, Float) -> SIMD3<Float>,
                        shade: ((Float, Float) -> Float)? = nil,
                        uvScale: SIMD2<Float> = SIMD2(1, 1)) -> SCNGeometry {
        let cols = uCount + 1, rows = vCount + 1
        var positions = [SIMD3<Float>](), normals = [SIMD3<Float>](), uvs = [SIMD2<Float>](), colors = [SIMD3<Float>]()
        positions.reserveCapacity(cols * rows)
        let e: Float = 0.0015
        for j in 0..<rows {
            let v = Float(j) / Float(vCount)
            for i in 0..<cols {
                let u = Float(i) / Float(uCount)
                let p = point(u, v)
                let du = point(u + e, v) - point(u - e, v)
                let dv = point(u, min(1, v + e)) - point(u, max(0, v - e))
                var n = simd_cross(du, dv)
                if simd_length(n) < 1e-9 {
                    // At a pole the u-direction vanishes: point straight away from the inside.
                    n = p - inside(u, v)
                }
                n = simd_normalize(n + SIMD3<Float>(repeating: 1e-7))
                if simd_dot(n, p - inside(u, v)) < 0 { n = -n }
                positions.append(p)
                normals.append(n)
                uvs.append(SIMD2(u * uvScale.x, v * uvScale.y))
                let c = shade?(u, v) ?? 1
                colors.append(SIMD3(c, c, c))
            }
        }
        var indices = [UInt32]()
        indices.reserveCapacity(uCount * vCount * 6)
        for j in 0..<vCount {
            for i in 0..<uCount {
                let a = UInt32(j * cols + i), b = a + 1, c = a + UInt32(cols), d = c + 1
                indices += [a, c, b, b, c, d]
            }
        }
        return geometry(positions, normals, uvs, colors, indices)
    }

    static func geometry(_ p: [SIMD3<Float>], _ n: [SIMD3<Float>], _ uv: [SIMD2<Float>], _ c: [SIMD3<Float>],
                         _ indices: [UInt32]) -> SCNGeometry {
        func source<T>(_ array: [T], _ semantic: SCNGeometrySource.Semantic, _ comps: Int) -> SCNGeometrySource {
            let data = array.withUnsafeBufferPointer { Data(buffer: $0) }
            return SCNGeometrySource(data: data, semantic: semantic, vectorCount: array.count, usesFloatComponents: true,
                                     componentsPerVector: comps, bytesPerComponent: 4, dataOffset: 0,
                                     dataStride: MemoryLayout<T>.stride)
        }
        let element = SCNGeometryElement(indices: indices, primitiveType: .triangles)
        return SCNGeometry(sources: [source(p, .vertex, 3), source(n, .normal, 3), source(uv, .texcoord, 2), source(c, .color, 3)],
                           elements: [element])
    }

    /// A tube round a curve: `spine(v)` is its middle, `radius(u, v)` how far out the skin is at each turn and step.
    static func tube(sides: Int = 48, steps: Int = 64, spine: @escaping (Float) -> SIMD3<Float>,
                     radius: @escaping (Float, Float) -> Float, shade: ((Float, Float) -> Float)? = nil,
                     uvScale: SIMD2<Float> = SIMD2(1, 1)) -> SCNGeometry {
        // A frame that turns with the curve without twisting.
        var frames: [(t: SIMD3<Float>, n: SIMD3<Float>, b: SIMD3<Float>)] = []
        let count = steps * 4
        for k in 0...count {
            let v = Float(k) / Float(count)
            let a = spine(max(0, v - 0.002)), b = spine(min(1, v + 0.002))
            let t = simd_normalize(b - a + SIMD3(0, 1e-6, 0))
            var n: SIMD3<Float>
            if let last = frames.last {
                n = last.n - simd_dot(last.n, t) * t
                if simd_length(n) < 1e-5 { n = last.b }
            } else {
                let up: SIMD3<Float> = abs(t.y) > 0.9 ? SIMD3(1, 0, 0) : SIMD3(0, 1, 0)
                n = simd_cross(t, up)
            }
            n = simd_normalize(n)
            frames.append((t, n, simd_normalize(simd_cross(t, n))))
        }
        func frame(_ v: Float) -> (t: SIMD3<Float>, n: SIMD3<Float>, b: SIMD3<Float>) {
            frames[min(count, max(0, Int((v * Float(count)).rounded())))]
        }
        return surface(u: sides, v: steps, point: { u, v in
            let f = frame(v)
            let a = u * 2 * .pi
            return spine(v) + (cos(a) * f.n + sin(a) * f.b) * radius(u, v)
        }, inside: { _, v in spine(v) }, shade: shade, uvScale: uvScale)
    }

    /// A round thing from its radius in each direction: `radius(direction)`, the direction a unit vector.
    static func blob(rings: Int = 48, segments: Int = 64, scale: SIMD3<Float> = SIMD3(1, 1, 1),
                     radius: @escaping (SIMD3<Float>) -> Float, shade: ((SIMD3<Float>) -> Float)? = nil) -> SCNGeometry {
        func dir(_ u: Float, _ v: Float) -> SIMD3<Float> {
            let th = v * .pi, ph = u * 2 * .pi
            return SIMD3(sin(th) * cos(ph), cos(th), sin(th) * sin(ph))
        }
        return surface(u: segments, v: rings, point: { u, v in
            let d = dir(u, v)
            return d * radius(d) * scale
        }, inside: { _, _ in .zero }, shade: shade.map { s in { u, v in s(dir(u, v)) } })
    }
}

/// Smooth value noise in 3D, for fur, fabric and lumps. Repeatable.
enum Noise {
    private static func hash(_ x: Int32, _ y: Int32, _ z: Int32) -> Float {
        var h = UInt32(bitPattern: x &* 374_761_393 &+ y &* 668_265_263 &+ z &* 1_274_126_177)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        h ^= h >> 16
        return Float(h & 0xFFFF) / 65535
    }

    static func value(_ p: SIMD3<Float>) -> Float {
        let i = SIMD3<Float>(floor(p.x), floor(p.y), floor(p.z))
        let f = p - i
        let s = f * f * (3 - 2 * f)
        let x = Int32(i.x), y = Int32(i.y), z = Int32(i.z)
        func h(_ a: Int32, _ b: Int32, _ c: Int32) -> Float { hash(x + a, y + b, z + c) }
        let x00 = h(0, 0, 0) + (h(1, 0, 0) - h(0, 0, 0)) * s.x
        let x10 = h(0, 1, 0) + (h(1, 1, 0) - h(0, 1, 0)) * s.x
        let x01 = h(0, 0, 1) + (h(1, 0, 1) - h(0, 0, 1)) * s.x
        let x11 = h(0, 1, 1) + (h(1, 1, 1) - h(0, 1, 1)) * s.x
        let y0 = x00 + (x10 - x00) * s.y, y1 = x01 + (x11 - x01) * s.y
        return y0 + (y1 - y0) * s.z
    }

    /// Several octaves, -0.5...0.5.
    static func fbm(_ p: SIMD3<Float>, octaves: Int = 4) -> Float {
        var sum: Float = 0, amp: Float = 0.5, q = p
        for _ in 0..<octaves {
            sum += (value(q) - 0.5) * amp
            q *= 2.03
            amp *= 0.5
        }
        return sum
    }
}

// MARK: - Materials

enum PropMaterial {
    static func pbr(_ color: UIColor, roughness: CGFloat, metal: CGFloat = 0, clearCoat: CGFloat = 0,
                    normal: UIImage? = nil, normalScale: Float = 1, normalIntensity: CGFloat = 1) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = color
        m.roughness.contents = roughness
        m.metalness.contents = metal
        if clearCoat > 0 {
            m.clearCoat.contents = clearCoat
            m.clearCoatRoughness.contents = 0.12
        }
        if let normal {
            m.normal.contents = normal
            m.normal.wrapS = .repeat
            m.normal.wrapT = .repeat
            m.normal.contentsTransform = SCNMatrix4MakeScale(normalScale, normalScale, 1)
            m.normal.intensity = normalIntensity
        }
        return m
    }

    /// A soft round light, for small glowing bulbs.
    static let glowDot: UIImage = image(CGSize(width: 64, height: 64)) { c in
        let colours = [UIColor.white.withAlphaComponent(0.9).cgColor, UIColor.white.withAlphaComponent(0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colours, locations: [0, 1])!
        c.drawRadialGradient(g, startCenter: CGPoint(x: 32, y: 32), startRadius: 0, endCenter: CGPoint(x: 32, y: 32), endRadius: 32,
                             options: [])
    }

    /// A fine woven texture as a normal map: felt and velvet catch the light in tiny ridges.
    static let fabricNormal: UIImage = normalMap(size: 256) { x, y in
        let fx = Float(x) / 256, fy = Float(y) / 256
        let weave = sin(fx * 2 * .pi * 48) * 0.25 + sin(fy * 2 * .pi * 48) * 0.25
        return weave + Noise.fbm(SIMD3(fx * 64, fy * 64, 0.5), octaves: 3) * 1.6
    }

    /// Fur: lots of short random strands.
    static let furNormal: UIImage = normalMap(size: 256, strength: 4.5) { x, y in
        let p = SIMD3(Float(x) / 256 * 90, Float(y) / 256 * 90, 3.1)
        return Noise.fbm(p, octaves: 3) + Noise.value(p * 2.7) * 0.4
    }

    /// Fine bumps for a pumpkin's skin.
    static let skinNormal: UIImage = normalMap(size: 256, strength: 1.4) { x, y in
        Noise.fbm(SIMD3(Float(x) / 256 * 40, Float(y) / 256 * 40, 7.7), octaves: 4)
    }

    /// A normal map from a repeating height field.
    static func normalMap(size n: Int, strength: Float = 2, height: (Int, Int) -> Float) -> UIImage {
        var h = [Float](repeating: 0, count: n * n)
        for y in 0..<n { for x in 0..<n { h[y * n + x] = height(x, y) } }
        var out = [UInt8](repeating: 255, count: n * n * 4)
        for y in 0..<n {
            for x in 0..<n {
                func at(_ i: Int, _ j: Int) -> Float { h[((j + n) % n) * n + (i + n) % n] }
                let dx = (at(x + 1, y) - at(x - 1, y)) * strength
                let dy = (at(x, y + 1) - at(x, y - 1)) * strength
                let len = sqrt(dx * dx + dy * dy + 1)
                let k = (y * n + x) * 4
                out[k] = UInt8(max(0, min(255, (-dx / len * 0.5 + 0.5) * 255)))
                out[k + 1] = UInt8(max(0, min(255, (dy / len * 0.5 + 0.5) * 255)))
                out[k + 2] = UInt8(max(0, min(255, (1 / len * 0.5 + 0.5) * 255)))
            }
        }
        let provider = CGDataProvider(data: Data(out) as CFData)!
        let image = CGImage(width: n, height: n, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                            provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }

    static func image(_ size: CGSize, opaque: Bool = false, draw: (CGContext) -> Void) -> UIImage {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = opaque
        return UIGraphicsImageRenderer(size: size, format: f).image { draw($0.cgContext) }
    }
}

// MARK: - The year's props

enum NoctisProps {
    /// What NOCTIS has on for `season`: a node to hang on the body (it hops and turns with it) and one for the sill beside
    /// it (it stays put).
    static func build(_ season: NoctisSeason) -> (worn: SCNNode?, beside: SCNNode?) {
        switch season {
        // No hat (Angelo, 18 Dec): Christmas is the presents and the fairy lights round NOCTIS.
        case .christmas: return (nil, christmasDecor())
        case .newYear: return (partyHat(), nil)
        case .valentine: return (nil, heart())
        case .easter: return (nil, eggs())
        case .halloween: return (nil, pumpkins())
        case .summer: return (sunglasses(), nil)
        case .none: return (nil, nil)
        }
    }

    /// A rounded rectangle, as a superellipse: `n` 2 is an ellipse, higher is squarer.
    static func superellipse(_ u: Float, a: Float, b: Float, n: Float) -> SIMD2<Float> {
        let t = u * 2 * .pi
        let c = cos(t), s = sin(t)
        let x = a * (c < 0 ? -1 : 1) * pow(abs(c), 2 / n)
        let z = b * (s < 0 ? -1 : 1) * pow(abs(s), 2 / n)
        return SIMD2(x, z)
    }

    // A red velvet hat made for NOCTIS's top: the brim follows the case's long, narrow top (9.1 by 3.4 cm), the cone rises
    // from it, rounds off and leans to one side, and a fluffy bobble sits on the tip. Every part is a closed, solid shape
    // drawn from both sides, so nothing shows through from any angle.
    static func santaHat() -> SCNNode {
        let hat = SCNNode()
        hat.name = "prop.santa"
        let topY: Float = 8.95, midZ: Float = 0.1
        let height: Float = 4.2, lean: Float = -2.6
        // The cone, slice by slice: each slice a rounded rectangle that turns into a circle as it rises.
        let centre: (Float) -> SIMD3<Float> = { v in
            SIMD3(lean * pow(v, 1.7), topY + height * (1 - pow(1 - v, 1.35)), midZ - 0.5 * v * v)
        }
        let cone = Mesh.surface(u: 96, v: 64, point: { u, v in
            let a: Float = 4.55 * pow(1 - v, 0.95) + 0.32
            let b: Float = 2.0 * pow(1 - v, 0.6) + 0.32
            let n: Float = 2 + 3.2 * pow(1 - v, 2)
            // Soft folds in the fabric, deepest near the brim.
            let fold = 1 + 0.045 * sin(u * 2 * .pi * 6 + v * 5) * (1 - v)
            let q = superellipse(u, a: a * fold, b: b * fold, n: n)
            let c = centre(v)
            return SIMD3(c.x + q.x, c.y, c.z + q.y)
        }, inside: { _, v in centre(v) }, shade: { u, v in
            0.8 + 0.2 * (0.5 + 0.5 * sin(u * 2 * .pi * 6 + v * 5)) - 0.12 * v
        }, uvScale: SIMD2(8, 6))
        let velvet = PropMaterial.pbr(UIColor(red: 0.74, green: 0.05, blue: 0.1, alpha: 1), roughness: 0.78,
                                      normal: PropMaterial.fabricNormal, normalScale: 1, normalIntensity: 0.35)
        velvet.isDoubleSided = true
        cone.materials = [velvet]
        let coneNode = SCNNode(geometry: cone)
        coneNode.castsShadow = true
        hat.addChildNode(coneNode)

        // The fur brim: a soft round roll that hugs the top, gently lumpy, never spiky.
        let fur = PropMaterial.pbr(UIColor(white: 0.96, alpha: 1), roughness: 1, normal: PropMaterial.furNormal,
                                   normalScale: 2, normalIntensity: 0.45)
        fur.isDoubleSided = true
        let ringA: Float = 4.95, ringB: Float = 2.3
        let brim = Mesh.tube(sides: 36, steps: 160, spine: { v in
            let q = superellipse(v, a: ringA, b: ringB, n: 4.2)
            return SIMD3(q.x, topY + 0.05, midZ + q.y)
        }, radius: { u, v in
            let q = superellipse(v, a: ringA, b: ringB, n: 4.2)
            let b = u * 2 * .pi
            let p = SIMD3<Float>(q.x + cos(b) * 0.8, sin(b) * 0.8, q.y) * 1.6
            return 0.78 * (1 + Noise.fbm(p, octaves: 3) * 0.16)
        }, shade: { u, v in
            let q = superellipse(v, a: ringA, b: ringB, n: 4.2)
            let p = SIMD3<Float>(q.x, Float(u) * 2, q.y) * 4
            return 0.9 + Noise.fbm(p, octaves: 3) * 0.2
        }, uvScale: SIMD2(3, 30))
        brim.materials = [fur]
        let brimNode = SCNNode(geometry: brim)
        brimNode.castsShadow = true
        hat.addChildNode(brimNode)

        // The bobble on the tip.
        let bobble = Mesh.blob(rings: 40, segments: 56, radius: { d in
            0.95 * (1 + Noise.fbm(d * 2.6, octaves: 3) * 0.14)
        }, shade: { d in 0.9 + Noise.fbm(d * 6, octaves: 3) * 0.2 })
        bobble.materials = [fur]
        let bobbleNode = SCNNode(geometry: bobble)
        let tip = centre(1)
        bobbleNode.position = SCNVector3(tip.x - 0.25, tip.y + 0.35, tip.z)
        bobbleNode.castsShadow = true
        hat.addChildNode(bobbleNode)
        return hat
    }

    // Christmas on the sill: three wrapped presents with ribbons and bows, and a string of little lights along the front.
    static func christmasDecor() -> SCNNode {
        let group = SCNNode()
        group.name = "prop.christmas"
        let gifts: [(size: SIMD3<Float>, at: SIMD3<Float>, turn: Float, paper: UIColor, ribbon: UIColor, pattern: Int)] = [
            (SIMD3(3.4, 2.9, 3.0), SIMD3(-7.7, 0, -0.2), 0.35, UIColor(red: 0.08, green: 0.32, blue: 0.22, alpha: 1),
             UIColor(red: 0.86, green: 0.1, blue: 0.14, alpha: 1), 0),
            (SIMD3(2.2, 1.9, 2.2), SIMD3(-6.3, 0, 3.1), -0.25, UIColor(red: 0.95, green: 0.93, blue: 0.88, alpha: 1),
             UIColor(red: 0.8, green: 0.62, blue: 0.24, alpha: 1), 1),
            (SIMD3(2.5, 2.1, 2.4), SIMD3(7.1, 0, 1.4), 0.5, UIColor(red: 0.72, green: 0.06, blue: 0.1, alpha: 1),
             UIColor(red: 0.96, green: 0.95, blue: 0.92, alpha: 1), 2),
        ]
        for g in gifts { group.addChildNode(gift(g.size, paper: g.paper, ribbon: g.ribbon, pattern: g.pattern, at: g.at, turn: g.turn)) }
        group.addChildNode(fairyLights())
        return group
    }

    private static func gift(_ size: SIMD3<Float>, paper: UIColor, ribbon: UIColor, pattern: Int, at: SIMD3<Float>, turn: Float) -> SCNNode {
        let node = SCNNode()
        let wrap = PropMaterial.image(CGSize(width: 256, height: 256), opaque: true) { c in
            c.setFillColor(paper.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 256, height: 256))
            var light: CGFloat = 0, a: CGFloat = 0
            paper.getWhite(&light, alpha: &a)
            let ink = light > 0.6 ? UIColor(red: 0.75, green: 0.1, blue: 0.12, alpha: 0.85) : UIColor(white: 1, alpha: 0.55)
            c.setFillColor(ink.cgColor)
            c.setStrokeColor(ink.cgColor)
            switch pattern {
            case 0:
                for x in stride(from: 0, to: 256, by: 32) { for y in stride(from: 0, to: 256, by: 32) {
                    let off = (y / 32) % 2 == 0 ? 0 : 16
                    c.fillEllipse(in: CGRect(x: x + off + 12, y: y + 12, width: 7, height: 7))
                } }
            case 1:
                c.setLineWidth(10)
                for i in stride(from: -256, to: 512, by: 40) {
                    c.move(to: CGPoint(x: i, y: 0)); c.addLine(to: CGPoint(x: i + 256, y: 256))
                }
                c.strokePath()
            default:
                c.setLineWidth(3)
                for x in stride(from: 16, to: 256, by: 48) { for y in stride(from: 16, to: 256, by: 48) {
                    // Little snowflakes.
                    for k in 0..<3 {
                        let ang = CGFloat(k) * .pi / 3
                        c.move(to: CGPoint(x: CGFloat(x) - cos(ang) * 9, y: CGFloat(y) - sin(ang) * 9))
                        c.addLine(to: CGPoint(x: CGFloat(x) + cos(ang) * 9, y: CGFloat(y) + sin(ang) * 9))
                    }
                } }
                c.strokePath()
            }
        }
        let paperMat = PropMaterial.pbr(.white, roughness: 0.55, clearCoat: 0.25)
        paperMat.diffuse.contents = wrap
        let box = SCNBox(width: CGFloat(size.x), height: CGFloat(size.y), length: CGFloat(size.z), chamferRadius: 0.12)
        box.materials = [paperMat]
        let boxNode = SCNNode(geometry: box)
        boxNode.position = SCNVector3(0, size.y / 2, 0)
        boxNode.castsShadow = true
        node.addChildNode(boxNode)
        let satin = PropMaterial.pbr(ribbon, roughness: 0.3, clearCoat: 0.6)
        let w: Float = min(size.x, size.z) * 0.16
        for (bw, bl) in [(w, size.z + 0.06), (size.x + 0.06, w)] {
            let band = SCNBox(width: CGFloat(bw), height: CGFloat(size.y + 0.06), length: CGFloat(bl), chamferRadius: 0.03)
            band.materials = [satin]
            let bandNode = SCNNode(geometry: band)
            bandNode.position = SCNVector3(0, size.y / 2, 0)
            node.addChildNode(bandNode)
        }
        // The bow: two loops and a knot.
        for side: Float in [-1, 1] {
            let loop = SCNTorus(ringRadius: CGFloat(w * 1.6), pipeRadius: CGFloat(w * 0.28))
            loop.materials = [satin]
            let loopNode = SCNNode(geometry: loop)
            loopNode.scale = SCNVector3(1, 1, 0.45)
            loopNode.eulerAngles = SCNVector3(0, 0, Float.pi / 2 - side * 0.55)
            loopNode.position = SCNVector3(side * w * 1.3, size.y + w * 0.9, 0)
            node.addChildNode(loopNode)
        }
        let knot = SCNSphere(radius: CGFloat(w * 0.5))
        knot.materials = [satin]
        let knotNode = SCNNode(geometry: knot)
        knotNode.position = SCNVector3(0, size.y + w * 0.3, 0)
        node.addChildNode(knotNode)
        node.position = SCNVector3(at.x, at.y, at.z)
        node.eulerAngles.y = turn
        return node
    }

    /// Tiny warm lights on a dark wire, draped along the front of the sill, each twinkling at its own pace.
    private static func fairyLights() -> SCNNode {
        let node = SCNNode()
        let wireMat = PropMaterial.pbr(UIColor(red: 0.1, green: 0.14, blue: 0.1, alpha: 1), roughness: 0.6)
        let z: Float = 7.6
        let spine: (Float) -> SIMD3<Float> = { v in
            let x = -22 + v * 44
            let sag = abs(sin(v * .pi * 5)) * 0.55
            return SIMD3(x, 0.18 + sag * 0.2, z + sag * 0.7)
        }
        let wire = Mesh.tube(sides: 8, steps: 200, spine: spine, radius: { _, _ in 0.045 })
        wire.materials = [wireMat]
        node.addChildNode(SCNNode(geometry: wire))
        let colours: [UIColor] = [UIColor(red: 1, green: 0.78, blue: 0.45, alpha: 1), UIColor(red: 1, green: 0.32, blue: 0.3, alpha: 1),
                                  UIColor(red: 0.45, green: 0.9, blue: 0.55, alpha: 1), UIColor(red: 0.45, green: 0.65, blue: 1, alpha: 1)]
        for i in 0..<28 {
            let v = (Float(i) + 0.5) / 28
            let p = spine(v)
            let bulb = SCNSphere(radius: 0.2)
            bulb.segmentCount = 16
            let m = SCNMaterial()
            m.lightingModel = .constant
            let colour = colours[i % colours.count]
            m.diffuse.contents = colour
            m.emission.contents = colour
            bulb.materials = [m]
            let b = SCNNode(geometry: bulb)
            b.position = SCNVector3(p.x, p.y + 0.12, p.z)
            b.scale = SCNVector3(0.8, 1.15, 0.8)
            let glow = SCNNode(geometry: SCNPlane(width: 1.3, height: 1.3))
            let g = SCNMaterial()
            g.lightingModel = .constant
            g.diffuse.contents = PropMaterial.glowDot
            g.multiply.contents = colour
            g.blendMode = .add
            g.writesToDepthBuffer = false
            glow.geometry?.materials = [g]
            glow.constraints = [SCNBillboardConstraint()]
            b.addChildNode(glow)
            let low = SCNAction.fadeOpacity(to: 0.45, duration: Double.random(in: 0.8...1.8))
            let high = SCNAction.fadeOpacity(to: 1, duration: Double.random(in: 0.8...1.8))
            low.timingMode = .easeInEaseOut; high.timingMode = .easeInEaseOut
            b.runAction(.sequence([.wait(duration: Double.random(in: 0...2)), .repeatForever(.sequence([low, high]))]))
            node.addChildNode(b)
        }
        return node
    }

    // A striped party cone in gold and midnight, with a little gold bobble and an elastic you can't see.
    static func partyHat() -> SCNNode {
        let hat = SCNNode()
        hat.name = "prop.party"
        let stripes = PropMaterial.image(CGSize(width: 512, height: 512)) { c in
            c.setFillColor(UIColor(red: 0.07, green: 0.08, blue: 0.2, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 512, height: 512))
            c.setFillColor(UIColor(red: 0.95, green: 0.74, blue: 0.3, alpha: 1).cgColor)
            for i in stride(from: -512, to: 1024, by: 64) {
                c.beginPath()
                c.move(to: CGPoint(x: CGFloat(i), y: 0))
                c.addLine(to: CGPoint(x: CGFloat(i) + 26, y: 0))
                c.addLine(to: CGPoint(x: CGFloat(i) + 26 + 256, y: 512))
                c.addLine(to: CGPoint(x: CGFloat(i) + 256, y: 512))
                c.fillPath()
            }
            c.setFillColor(UIColor.white.withAlphaComponent(0.9).cgColor)
            var seed: UInt64 = 5
            for _ in 0..<70 {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1
                let x = CGFloat(seed >> 40 & 511), y = CGFloat(seed >> 20 & 511)
                c.fillEllipse(in: CGRect(x: x, y: y, width: 5, height: 5))
            }
        }
        let cone = Mesh.tube(sides: 64, steps: 40, spine: { v in SIMD3(0, v * 6.2, 0) },
                             radius: { _, v in 2.5 * (1 - v) + 0.05 }, uvScale: SIMD2(3, 1))
        let m = PropMaterial.pbr(.white, roughness: 0.45, metal: 0.25)
        m.diffuse.contents = stripes
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        cone.materials = [m]
        let coneNode = SCNNode(geometry: cone)
        coneNode.castsShadow = true
        hat.addChildNode(coneNode)
        let tinsel = Mesh.blob(rings: 32, segments: 48, radius: { d in 0.75 * (1 + Noise.fbm(d * 6, octaves: 3) * 0.7) })
        tinsel.materials = [PropMaterial.pbr(UIColor(red: 1, green: 0.8, blue: 0.35, alpha: 1), roughness: 0.3, metal: 0.9)]
        let top = SCNNode(geometry: tinsel)
        top.position = SCNVector3(0, 6.3, 0)
        hat.addChildNode(top)
        hat.position = SCNVector3(1.2, 9.0, -1.0)
        hat.eulerAngles = SCNVector3(-0.05, 0, -0.32)
        return hat
    }

    // Sunglasses pushed up on top, the way you'd wear them on your head: never over the screen.
    static func sunglasses() -> SCNNode {
        let glasses = SCNNode()
        glasses.name = "prop.sunglasses"
        let frame = PropMaterial.pbr(UIColor(red: 0.08, green: 0.07, blue: 0.07, alpha: 1), roughness: 0.25, clearCoat: 0.8)
        let lens = PropMaterial.pbr(UIColor(red: 0.12, green: 0.2, blue: 0.28, alpha: 0.85), roughness: 0.05, metal: 0.6, clearCoat: 1)
        lens.transparency = 0.85
        for side: Float in [-1, 1] {
            let path = UIBezierPath(roundedRect: CGRect(x: -1.55, y: -1.1, width: 3.1, height: 2.2), cornerRadius: 0.95)
            let rim = SCNShape(path: path, extrusionDepth: 0.22)
            rim.chamferRadius = 0.08
            rim.materials = [frame]
            let rimNode = SCNNode(geometry: rim)
            rimNode.position = SCNVector3(side * 1.85, 0, 0)
            glasses.addChildNode(rimNode)
            let inner = UIBezierPath(roundedRect: CGRect(x: -1.3, y: -0.88, width: 2.6, height: 1.76), cornerRadius: 0.8)
            let glass = SCNShape(path: inner, extrusionDepth: 0.06)
            glass.materials = [lens]
            let glassNode = SCNNode(geometry: glass)
            glassNode.position = SCNVector3(side * 1.85, 0, 0.13)
            glasses.addChildNode(glassNode)
            let arm = SCNNode(geometry: SCNBox(width: 0.16, height: 0.22, length: 5.4, chamferRadius: 0.07))
            arm.geometry?.materials = [frame]
            arm.position = SCNVector3(side * 3.35, 0.25, -2.6)
            glasses.addChildNode(arm)
        }
        let bridge = SCNNode(geometry: SCNBox(width: 0.7, height: 0.2, length: 0.2, chamferRadius: 0.08))
        bridge.geometry?.materials = [frame]
        bridge.position = SCNVector3(0, 0.45, 0)
        glasses.addChildNode(bridge)
        // Resting on the top edge, leaning back.
        glasses.position = SCNVector3(0, 9.45, 1.9)
        glasses.eulerAngles.x = -1.25
        return glasses
    }

    // Two pumpkins on the sill: a big ribbed one and a little one tucked in front, with curly stems.
    static func pumpkins() -> SCNNode {
        let group = SCNNode()
        group.name = "prop.pumpkins"
        // Close in on either side: the home page shows only about 8 cm each way of NOCTIS's middle.
        let big = pumpkin(radius: 3.0, ribs: 10, height: 0.74, hue: 0)
        big.position = SCNVector3(-8.4, 0, -0.8)
        big.eulerAngles.y = 0.4
        group.addChildNode(big)
        let small = pumpkin(radius: 1.7, ribs: 8, height: 0.8, hue: 1)
        small.position = SCNVector3(7.0, 0, 3.0)
        small.eulerAngles.y = -0.7
        group.addChildNode(small)
        return group
    }

    static func pumpkin(radius r: Float, ribs: Float, height: Float, hue: Int) -> SCNNode {
        let node = SCNNode()
        let shape: (SIMD3<Float>) -> Float = { d in
            let ph = atan2(d.z, d.x)
            let groove = exp(-pow(sin(ph * ribs / 2), 2) / 0.03)
            let lumps = Noise.fbm(d * 2.4, octaves: 3) * 0.05
            // Pulled in at the top and bottom, where the stem and the blossom end sit.
            let poles = pow(abs(d.y), 6) * 0.22
            return 1 - 0.09 * groove + lumps - poles
        }
        let body = Mesh.blob(rings: 64, segments: 128, scale: SIMD3(r, r * height, r), radius: shape, shade: { d in
            let ph = atan2(d.z, d.x)
            let groove = exp(-pow(sin(ph * ribs / 2), 2) / 0.05)
            return 1 - 0.32 * groove - 0.18 * max(0, -d.y) + Noise.fbm(d * 9, octaves: 3) * 0.2
        })
        let orange = hue == 0 ? UIColor(red: 0.93, green: 0.45, blue: 0.1, alpha: 1) : UIColor(red: 0.96, green: 0.58, blue: 0.16, alpha: 1)
        body.materials = [PropMaterial.pbr(orange, roughness: 0.5, clearCoat: 0.25, normal: PropMaterial.skinNormal,
                                           normalScale: 3, normalIntensity: 0.5)]
        let bodyNode = SCNNode(geometry: body)
        bodyNode.position = SCNVector3(0, r * height * 0.97, 0)
        bodyNode.castsShadow = true
        node.addChildNode(bodyNode)

        // The stem: a ridged, twisted stalk that leans and curls over at the end.
        let stemLength = r * 0.42
        let stem = Mesh.tube(sides: 36, steps: 40, spine: { v in
            SIMD3(sin(v * 1.6) * stemLength * 0.45, v * stemLength, cos(v * 1.6) * stemLength * 0.12 - stemLength * 0.12)
        }, radius: { u, v in
            let ridge = 1 + 0.12 * cos(u * 2 * .pi * 6 + v * 3)
            return r * (0.13 - 0.05 * v) * ridge * (v < 0.08 ? 1.4 - v * 5 : 1)
        }, shade: { u, v in 0.75 + 0.25 * cos(u * 2 * .pi * 6 + v * 3) })
        stem.materials = [PropMaterial.pbr(UIColor(red: 0.36, green: 0.33, blue: 0.17, alpha: 1), roughness: 0.9,
                                           normal: PropMaterial.skinNormal, normalScale: 6, normalIntensity: 0.8)]
        let stemNode = SCNNode(geometry: stem)
        stemNode.position = SCNVector3(0, r * height * 1.86, 0)
        node.addChildNode(stemNode)

        // A thin curly vine.
        let vine = Mesh.tube(sides: 12, steps: 80, spine: { v in
            let a = v * 4 * .pi
            return SIMD3(cos(a) * (0.5 + v) * r * 0.18 + r * 0.12, v * r * 0.2, sin(a) * (0.5 + v) * r * 0.18)
        }, radius: { _, v in r * 0.018 * (1 - v * 0.6) })
        vine.materials = [PropMaterial.pbr(UIColor(red: 0.3, green: 0.45, blue: 0.16, alpha: 1), roughness: 0.6)]
        let vineNode = SCNNode(geometry: vine)
        vineNode.position = SCNVector3(0, r * height * 1.9, 0)
        node.addChildNode(vineNode)
        return node
    }

    // A glossy red heart, leaning against NOCTIS's side.
    static func heart() -> SCNNode {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 0, y: -2.6))
        p.addCurve(to: CGPoint(x: -2.7, y: 0.9), controlPoint1: CGPoint(x: -1.4, y: -1.5), controlPoint2: CGPoint(x: -2.9, y: -0.4))
        p.addCurve(to: CGPoint(x: 0, y: 1.6), controlPoint1: CGPoint(x: -2.5, y: 2.6), controlPoint2: CGPoint(x: -0.4, y: 2.8))
        p.addCurve(to: CGPoint(x: 2.7, y: 0.9), controlPoint1: CGPoint(x: 0.4, y: 2.8), controlPoint2: CGPoint(x: 2.5, y: 2.6))
        p.addCurve(to: CGPoint(x: 0, y: -2.6), controlPoint1: CGPoint(x: 2.9, y: -0.4), controlPoint2: CGPoint(x: 1.4, y: -1.5))
        p.close()
        p.flatness = 0.01
        let shape = SCNShape(path: p, extrusionDepth: 1.3)
        shape.chamferRadius = 0.6
        shape.chamferMode = .both
        shape.materials = [PropMaterial.pbr(UIColor(red: 0.82, green: 0.06, blue: 0.16, alpha: 1), roughness: 0.18, clearCoat: 1)]
        let node = SCNNode(geometry: shape)
        node.name = "prop.heart"
        node.castsShadow = true
        node.position = SCNVector3(7.3, 2.1, 2.4)
        node.scale = SCNVector3(0.8, 0.8, 0.8)
        node.eulerAngles = SCNVector3(0, -0.5, 0.18)
        return node
    }

    // Two painted eggs on the sill.
    static func eggs() -> SCNNode {
        let group = SCNNode()
        group.name = "prop.eggs"
        let palettes: [[UIColor]] = [
            [UIColor(red: 0.72, green: 0.85, blue: 0.98, alpha: 1), UIColor(red: 1, green: 0.85, blue: 0.5, alpha: 1), .white],
            [UIColor(red: 0.98, green: 0.76, blue: 0.84, alpha: 1), UIColor(red: 0.62, green: 0.86, blue: 0.7, alpha: 1), .white],
        ]
        for (i, colors) in palettes.enumerated() {
            let paint = PropMaterial.image(CGSize(width: 512, height: 256), opaque: true) { c in
                c.setFillColor(colors[0].cgColor)
                c.fill(CGRect(x: 0, y: 0, width: 512, height: 256))
                c.setStrokeColor(colors[1].cgColor)
                c.setLineWidth(14)
                for band in [86.0, 170.0] {
                    c.beginPath()
                    for x in stride(from: 0.0, through: 512.0, by: 32) {
                        let y = band + ((Int(x / 32) % 2 == 0) ? -12 : 12)
                        if x == 0 { c.move(to: CGPoint(x: x, y: y)) } else { c.addLine(to: CGPoint(x: x, y: y)) }
                    }
                    c.strokePath()
                }
                c.setFillColor(colors[2].cgColor)
                for k in 0..<16 { c.fillEllipse(in: CGRect(x: Double(k) * 32 + 10, y: 120, width: 12, height: 12)) }
            }
            let egg = Mesh.blob(rings: 48, segments: 64, scale: SIMD3(1.55, 2.05, 1.55), radius: { d in 1 - 0.12 * d.y })
            let m = PropMaterial.pbr(.white, roughness: 0.35, clearCoat: 0.4)
            m.diffuse.contents = paint
            egg.materials = [m]
            let node = SCNNode(geometry: egg)
            node.castsShadow = true
            node.position = i == 0 ? SCNVector3(7.0, 1.7, 2.4) : SCNVector3(-7.6, 1.6, 0.6)
            node.eulerAngles = i == 0 ? SCNVector3(0, 0, -0.12) : SCNVector3(0.3, 0, 1.25)
            if i == 1 { node.position.y = 1.55 }
            group.addChildNode(node)
        }
        return group
    }
}

// MARK: - Steam

enum NoctisSteam {
    /// A soft round puff for the steam's particles.
    static let puff: UIImage = PropMaterial.image(CGSize(width: 128, height: 128)) { c in
        let colors = [UIColor(white: 1, alpha: 0.9).cgColor, UIColor(white: 1, alpha: 0.35).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.45, 1])!
        c.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 64, options: [])
    }

    /// Puffs blowing out of one side and curling up.
    static func system(side: Float) -> SCNParticleSystem {
        let s = SCNParticleSystem()
        s.particleImage = puff
        s.birthRate = 0
        s.emissionDuration = 1
        s.loops = true
        s.particleLifeSpan = 1.5
        s.particleLifeSpanVariation = 0.4
        s.particleVelocity = 9
        s.particleVelocityVariation = 3
        s.emittingDirection = SCNVector3(side, 0.55, 0.15)
        s.spreadingAngle = 22
        s.acceleration = SCNVector3(0, 7, 0)
        s.dampingFactor = 1.4
        s.particleSize = 0.7
        s.particleSizeVariation = 0.25
        s.particleColor = UIColor(white: 0.97, alpha: 0.85)
        s.particleAngleVariation = 180
        s.particleAngularVelocity = 30
        s.particleAngularVelocityVariation = 60
        s.blendMode = .alpha
        s.isLightingEnabled = false
        s.sortingMode = .distance
        s.emitterShape = SCNSphere(radius: 0.35)
        s.birthLocation = .volume
        let grow = CAKeyframeAnimation()
        grow.values = [0.5, 1.6, 3.2]
        grow.keyTimes = [0, 0.4, 1]
        s.propertyControllers = [
            .size: SCNParticlePropertyController(animation: grow),
            .opacity: SCNParticlePropertyController(animation: {
                let fade = CAKeyframeAnimation()
                fade.values = [0, 0.9, 0.55, 0]
                fade.keyTimes = [0, 0.12, 0.55, 1]
                return fade
            }()),
        ]
        return s
    }
}

// MARK: - The screen's own pictures

enum NoctisScreenArt {
    /// The screen when an alarm has just been set: the time in thin white numerals, and a tick drawn under it. `tick` is how
    /// much of the tick is drawn, 0...1.
    static func alarmSet(time: String, suffix: String?, tick: CGFloat) -> UIImage {
        let n: CGFloat = 512
        return PropMaterial.image(CGSize(width: n, height: n)) { c in
            // Black like the glass, so the eyes underneath never show through.
            c.setFillColor(UIColor(white: 0.004, alpha: 1).cgColor)
            c.addPath(UIBezierPath(roundedRect: CGRect(x: 0, y: 0, width: n, height: n), cornerRadius: 8).cgPath)
            c.fillPath()
            let font = UIFont(name: "Sora-Thin", size: 168) ?? .systemFont(ofSize: 168, weight: .thin)
            let small = UIFont(name: "Sora-Light", size: 44) ?? .systemFont(ofSize: 44, weight: .light)
            let text = NSMutableAttributedString(string: time, attributes: [.font: font, .foregroundColor: UIColor.white, .kern: -4])
            if let suffix { text.append(NSAttributedString(string: " " + suffix, attributes: [.font: small, .foregroundColor: UIColor.white])) }
            var size = text.size()
            var scale: CGFloat = 1
            if size.width > n * 0.86 { scale = n * 0.86 / size.width; size = CGSize(width: size.width * scale, height: size.height * scale) }
            UIGraphicsPushContext(c)
            c.saveGState()
            c.translateBy(x: (n - size.width) / 2, y: n * 0.36 - size.height / 2)
            c.scaleBy(x: scale, y: scale)
            text.draw(at: .zero)
            c.restoreGState()
            UIGraphicsPopContext()

            guard tick > 0 else { return }
            // The tick, drawn from its short arm to the tip of the long one, in NOCTIS's warm dawn colour with a glow.
            let a = CGPoint(x: n * 0.36, y: n * 0.70), b = CGPoint(x: n * 0.46, y: n * 0.80), d = CGPoint(x: n * 0.66, y: n * 0.58)
            let first = hypot(b.x - a.x, b.y - a.y), second = hypot(d.x - b.x, d.y - b.y)
            let drawn = (first + second) * min(tick, 1)
            let path = CGMutablePath()
            path.move(to: a)
            if drawn <= first {
                path.addLine(to: CGPoint(x: a.x + (b.x - a.x) * drawn / first, y: a.y + (b.y - a.y) * drawn / first))
            } else {
                path.addLine(to: b)
                let k = (drawn - first) / second
                path.addLine(to: CGPoint(x: b.x + (d.x - b.x) * k, y: b.y + (d.y - b.y) * k))
            }
            let dawn = UIColor(red: 1, green: 0.82, blue: 0.64, alpha: 1)
            c.setLineCap(.round)
            c.setLineJoin(.round)
            c.setShadow(offset: .zero, blur: 22, color: dawn.withAlphaComponent(0.9).cgColor)
            c.setStrokeColor(dawn.cgColor)
            c.setLineWidth(20)
            c.addPath(path)
            c.strokePath()
        }
    }
}
