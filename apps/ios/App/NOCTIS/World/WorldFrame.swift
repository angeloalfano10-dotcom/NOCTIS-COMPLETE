import Foundation
import NoctisCore
import simd

/// One moment of the world, worked out for the graphics chip: where the camera is, where the light comes from, what the face does.
/// The numbers go across in the order `World.metal` reads them.
struct WorldFrame {
    static let distance = 144.0

    var numbers: [SIMD4<Float>] = []
    var hidden = false
    /// NOCTIS's own place in the world, and its glass.
    var body = matrix_identity_float4x4
    var glass = matrix_identity_float4x4
    var face: [SIMD4<Float>] = []

    struct Object {
        var model: float4x4
        var grow: SIMD4<Float>
        var air: SIMD4<Float>
        var numbers: [SIMD4<Float>] { [model.columns.0, model.columns.1, model.columns.2, model.columns.3, grow, air] }
    }

    struct Rock {
        var mesh: RangeMesh
        var object: Object
        var castsShadow: Bool
    }

    var rocks: [Rock] = []

    /// Whether drawing `other` would give the same picture.
    func looks(like other: WorldFrame) -> Bool {
        numbers == other.numbers && hidden == other.hidden && body == other.body && glass == other.glass && face == other.face
            && rocks.count == other.rocks.count
            && zip(rocks, other.rocks).allSatisfy { $0.mesh === $1.mesh && $0.object.numbers == $1.object.numbers }
    }
}

/// Where the camera stands, kept so a finger on the screen can be found on the water.
struct WorldCamera {
    var pitch = 0.0, k = 20.0, horizon = 430.0, middle = 437.0
    var position = SIMD3<Double>(0, 30, 144)

    /// Where on the lake a point of the page lands, in centimetres. Nil above the horizon.
    func lake(x: Double, y: Double) -> (x: Double, z: Double)? {
        let d = WorldFrame.distance, a = (middle - y) / k / d, c = cos(pitch), n = sin(pitch)
        let dy = a * c - n, dz = -a * n - c
        guard dy < -1e-3 else { return nil }
        let t = position.y / -dy
        return (position.x + (x - 201) / k / d * t, position.z + dz * t)
    }
}

private struct Lamp {
    let minute: Double
    let color: SIMD3<Double>
    let power: Double

    init(_ minute: Double, _ hex: Int, _ power: Double) {
        func linear(_ v: Int) -> Double {
            let c = Double(v & 255) / 255
            return c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        self.minute = minute
        color = SIMD3(linear(hex >> 16), linear(hex >> 8), linear(hex))
        self.power = power
    }

    static let day = [Lamp(0, 0xc3ceff, 0.5), Lamp(300, 0xc3ceff, 0.5), Lamp(352, 0xb58fae, 0.5), Lamp(385, 0xff8a52, 1.05),
                      Lamp(415, 0xffb482, 1.5), Lamp(560, 0xffe9d2, 1.35), Lamp(1020, 0xffd3a0, 1.1), Lamp(1110, 0xffa777, 1),
                      Lamp(1180, 0x8f97d8, 0.5), Lamp(1240, 0xc3ceff, 0.5), Lamp(1440, 0xc3ceff, 0.5)]
}

private let haze: [(height: Double, color: SIMD3<Double>)] = [
    (-18, SIMD3(0.0062, 0.0088, 0.0185)), (-8, SIMD3(0.05, 0.043, 0.088)), (-2, SIMD3(0.4, 0.16, 0.1)),
    (5, SIMD3(0.62, 0.36, 0.2)), (24, SIMD3(0.45, 0.52, 0.58)),
]

func translation(_ x: Double, _ y: Double, _ z: Double) -> float4x4 {
    float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, 1, 0, 0), SIMD4(0, 0, 1, 0), SIMD4(Float(x), Float(y), Float(z), 1))
}
func scaling(_ x: Double, _ y: Double, _ z: Double) -> float4x4 {
    float4x4(diagonal: SIMD4(Float(x), Float(y), Float(z), 1))
}
private func rotationX(_ a: Double) -> float4x4 {
    let c = Float(cos(a)), s = Float(sin(a))
    return float4x4(SIMD4(1, 0, 0, 0), SIMD4(0, c, s, 0), SIMD4(0, -s, c, 0), SIMD4(0, 0, 0, 1))
}
private func rotationY(_ a: Double) -> float4x4 {
    let c = Float(cos(a)), s = Float(sin(a))
    return float4x4(SIMD4(c, 0, -s, 0), SIMD4(0, 1, 0, 0), SIMD4(s, 0, c, 0), SIMD4(0, 0, 0, 1))
}
/// Depth from 0 near to 1 far, looking along -z.
private func perspective(top: Double, aspect: Double, near: Double, far: Double) -> float4x4 {
    float4x4(SIMD4(Float(1 / (top * aspect)), 0, 0, 0), SIMD4(0, Float(1 / top), 0, 0),
             SIMD4(0, 0, Float(far / (near - far)), -1), SIMD4(0, 0, Float(near * far / (near - far)), 0))
}
private func looking(from eye: SIMD3<Float>, at target: SIMD3<Float>) -> float4x4 {
    let z = simd_normalize(eye - target), x = simd_normalize(simd_cross(SIMD3(0, 1, 0), z)), y = simd_cross(z, x)
    return float4x4(SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                    SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1))
}

extension World {
    /// Everything the shaders need for this moment.
    /// - Parameter pageWidth: 402, unless the picture is wider than a phone.
    func frame(pageWidth: Double = 402) -> WorldFrame {
        var out = WorldFrame()
        let d = WorldFrame.distance, f = fit, height = pageHeight, middle = height / 2
        let shrink = 0.35 + 0.65 * f

        // The day.
        let (altitude, md) = sun(at: day.value)
        var i = 1
        while i < Lamp.day.count - 1, Lamp.day[i].minute < md { i += 1 }
        let a = Lamp.day[i - 1], b = Lamp.day[i], part = clamp((md - a.minute) / (b.minute - a.minute), 0, 1)
        let lampColor = simd_mix(a.color, b.color, SIMD3(repeating: part)), power = mix(a.power, b.power, part)
        var j = 1
        while j < haze.count - 1, haze[j].height < altitude { j += 1 }
        let mist = simd_mix(haze[j - 1].color, haze[j].color,
                            SIMD3(repeating: clamp((altitude - haze[j - 1].height) / (haze[j].height - haze[j - 1].height), 0, 1)))
        let h = clamp(house.value, 0, 1), rk = clamp(rake.value, 0, 1), w = (md - 360) / 1440 * 2 * .pi
        let from = simd_normalize(SIMD3(mix(cos(w) * 0.84, 0.88, rk), mix(0.44 + 0.4 * abs(sin(w)), 0.42, rk), mix(0.55, 0.2, rk)))

        // The camera.
        let kk = max(4, k.value * shrink), horizon = hor.value * f - scroll + swayY.value * 260
        let pitch = atan((middle - horizon) / (d * kk)), up = (middle - (y.value * f - scroll)) / kk
        let eye = SIMD3(swayX.value * 9, max(0.4, 4.6 + d * sin(pitch) - up * cos(pitch)), z.value + d * cos(pitch) + up * sin(pitch))
        camera = WorldCamera(pitch: pitch, k: kk, horizon: horizon, middle: middle, position: eye)
        let project = perspective(top: height / kk / 2 / d, aspect: pageWidth / height, near: 5, far: 900)
        let view = rotationX(pitch) * translation(-eye.x, -eye.y, -eye.z)
        let world = project * view, mirror = world * scaling(1, -1, 1)

        // The lamp.
        let target = SIMD3<Double>(0, 3, z.value - 8), key = target + from * 90
        let lampView = perspective(top: tan(0.34), aspect: 1, near: 30, far: 170) * looking(from: SIMD3<Float>(key), at: SIMD3<Float>(target))
        // Cloud and fog take some of the light away.
        let clouded = clamp(cover.value, 0, 1), foggy = clamp(fog.value, 0, 1)
        let strength = (0.12 + 0.88 * h) * power * (3.1 + max(-0.5, flash.value) * 2.6) * (1 - 0.4 * max(clouded * clouded, foggy))
        let breath = 0.5 + 0.5 * cos(time * 0.9)
        let rim = simd_mix(lampColor, SIMD3(repeating: 1), SIMD3(repeating: 0.3)) * (mix(0.25 + 0.4 * breath, 1.7, h) * (1 - rk * 0.4))
        let second = mix(0.1, 0.7, h) * (1 - rk * 0.5) / max(0.01, mix(0.25 + 0.4 * breath, 1.7, h) * (1 - rk * 0.4))
        let most = max(lampColor.x, lampColor.y, lampColor.z)
        func keep(_ c: Double) -> Double { min(1.35, pow(most / max(c, 0.05), 0.72)) * 0.86 }
        let air = 0.16 + 1.5 * smooth(-12, 6, altitude)

        let morning = md < 720
        let sunX = (morning ? 292 + (md - 390) * 0.42 : 96 + (md - 1110) * 0.3) - swayX.value * 90
        let sunY = altitude > 0 ? 100 * (1 - exp(-altitude * 0.11)) - 4 : altitude * 11 - 4

        func f4(_ x: Double, _ y: Double, _ z: Double, _ w: Double) -> SIMD4<Float> { SIMD4(Float(x), Float(y), Float(z), Float(w)) }
        func f4(_ v: SIMD3<Double>, _ w: Double) -> SIMD4<Float> { f4(v.x, v.y, v.z, w) }
        var n: [SIMD4<Float>] = []
        n.reserveCapacity(40)
        for m in [world, mirror, lampView] { n += [m.columns.0, m.columns.1, m.columns.2, m.columns.3] }
        n.append(f4(1, 201 - pageWidth / 2, pageWidth, middle))
        n.append(f4(altitude, day.value / 1440 * 2 * .pi, tail.value / 1440 * 2 * .pi, time.truncatingRemainder(dividingBy: 3600)))
        n.append(f4(horizon, max(0, star.value), 201 - swayX.value * 60, horizon - (pole.value * f - scroll)))
        n.append(f4(sunX, sunY, 201, horizon - (clockY.value * f - scroll)))
        n.append(f4(min(1, clockSeen.value * 1.7), dusk.value * f - scroll, pitch, kk))
        n.append(f4(eye, height))
        n.append(f4(key, cos(0.34)))
        n.append(f4(from, strength))
        n.append(f4(lampColor, 1))
        n.append(f4(rim, second))
        n.append(f4(SIMD3(0.34, 0.47, 0.86) * air, 0))
        n.append(f4(mist * air, 0))
        n.append(f4(mist, smooth(-9, 2, altitude)))
        n.append(f4(keep(lampColor.x), keep(lampColor.y), keep(lampColor.z), 1))
        n += drops
        // Rain and snow fall more softly beside a sleeper. Lightning is one slow glow now and then, never with Reduce Motion.
        let calm = mix(0.45, 1, h), beat = time.truncatingRemainder(dividingBy: 13)
        let glow = !still && beat < 1.2 ? pow(sin(beat / 1.2 * .pi), 2) * clamp(thunder.value, 0, 1) * h : 0
        n.append(f4(clouded, foggy, clamp(rain.value, 0, 1) * calm, clamp(snow.value, 0, 1) * calm))
        n.append(f4(glow, clamp(gloom.value, 0, 1), 0, 0))
        out.numbers = n

        // NOCTIS: it squashes a little as it lands.
        let lift = hop.value, tall = 1 + clamp(lift, -0.5, 0.5) * 0.09, broad = 1 / tall.squareRoot()
        out.body = translation(away.value, max(0, lift), 0) * rotationY(facing) * scaling(broad, tall, broad) * translation(0, 0, 0.92)
        out.glass = out.body * translation(0, 4.734, 2.39) * rotationX(-.pi / 18)
        out.hidden = away.value < -30
        let pose = face.pose(at: time)
        // Sad, NOCTIS's screen is dimmer and hardly glows: it can be told apart at a glance.
        let sad = face.feeling == .sad, shine = sad ? 0.7 : 1.0, halo = sad ? 0.35 : 1.0
        out.face = [pose.left, pose.right, pose.gaze,
                    f4(mix(0.3, 1, h) * shine, (0.5 + 0.5 * h) * halo + max(0, flash.value) * 0.8, clamp(art.value, 0, 1), clamp(tick.value, 0, 1))]

        // The mountains.
        let size = big.value, lit = clamp(touch.value, 0, 1)
        func object(_ model: float4x4, grow: Double, hot: Double, air: (Double, Double), touch: Double = 0) -> WorldFrame.Object {
            .init(model: model, grow: f4(grow, hot, (mark.value - 0.5) * Double(Terrain.length), touch), air: f4(air.0, air.1, 0, 0))
        }
        if let alps = ranges.alps {
            let risen = smooth(0, 1, ranges.alpsUp)
            let model: float4x4, haze: (Double, Double)
            if place == .nights {
                model = translation(0, 0, z.value - 122) * scaling(1.25, 1.25 * risen, 1.25)
                haze = (170, 330)
            } else {
                let back = World.far + (Double(Terrain.depth) / 2 - Double(Terrain.alpsDepth) / 2 + 0.6) * size
                model = translation(0, 0, back) * scaling(size, size * risen, size)
                haze = (182 + (size - 1) * 8, 250 + (size - 1) * 46)
            }
            out.rocks.append(.init(mesh: alps, object: object(model, grow: 99, hot: 0, air: haze), castsShadow: false))
        }
        if ranges.visible == .shelf {
            for item in ranges.shelfItems {
                let model = translation(0, 0, item.z) * scaling(1, item.height, 1)
                out.rocks.append(.init(mesh: item.mesh, object: object(model, grow: 1, hot: 0, air: (150, 232)), castsShadow: true))
            }
        } else if let one = ranges.one, ranges.rise.value > 0.001 {
            let model = translation(0, 0, World.far) * scaling(size, size, size)
            out.rocks.append(.init(mesh: one, object: object(model, grow: clamp(ranges.rise.value, 0, 1), hot: clamp(ranges.hot.value, 0, 1),
                                                             air: (182, 300), touch: lit), castsShadow: true))
        }
        return out
    }
}
