import SceneKit
import SwiftUI
import UIKit
import NoctisCore

/// The night screen's world: NOCTIS asleep, floating in space. It arrives there from the home page: it jumps off its sill
/// and the night screen follows it up, past the clouds, over the curve of the Earth, out into the stars, until it settles
/// between the Sun and Jupiter and closes its eyes. Shooting stars cross now and then; Jupiter turns, its moons go round;
/// little z's drift up from NOCTIS.
///
/// Everything is drawn here, in code: the star map with the Milky Way, Jupiter's belts and Great Red Spot, Saturn's rings,
/// the Earth with its clouds and thin blue air. Centimetres round NOCTIS, which stands at the origin.
@MainActor
final class SpaceNight {
    let scene = SCNScene()
    let camera = SCNNode()

    private let noctis = SCNNode()
    private let float = SCNNode()
    private let stars = SCNNode()
    private let sun = SCNNode()
    private let jupiter = SCNNode()
    private let jupiterSpin = SCNNode()
    private let saturn = SCNNode()
    private let earth = SCNNode()
    private let earthTurn = SCNNode()
    private let streaks = SCNNode()
    private var clouds: SCNParticleSystem?
    private var eyes = SCNNode()
    private let glints = SCNNode()
    /// The home page's sky, on a big card far behind everything, that falls away as NOCTIS rises.
    private let backdrop = SCNNode()
    private let streakRush = SCNNode()
    private let still: Bool
    /// Half of what a hat adds on top: NOCTIS's middle sits that much below the middle of what is seen.
    private var hatLift: Float = 0
    /// Where NOCTIS floats once it has arrived, worked out from the gap the night screen leaves for it.
    private var rest = SCNVector3(0, 4.6, 0)
    private var screen = CGSize(width: 402, height: 874)
    private var settled = false

    /// The camera: 60 cm in front, 38 degrees tall, lifted so NOCTIS sits low in the middle of the screen, under the clock.
    static let cameraZ: Float = 60
    static let cameraY: Float = 10.2
    static let fov: Float = 38

    /// One made ahead, at Start sleep, while NOCTIS crouches on its sill: building space takes a moment.
    private static var ready: SpaceNight?

    static func prepare(season: NoctisSeason) {
        if ready == nil { ready = SpaceNight(still: false, season: season) }
    }

    /// The one made ahead, if it suits, or a new one.
    static func take(still: Bool, season: NoctisSeason) -> SpaceNight {
        defer { ready = nil }
        if let ready, !still, ready.season == season { return ready }
        return SpaceNight(still: still, season: season)
    }

    private let season: NoctisSeason

    init(still: Bool, season: NoctisSeason) {
        self.season = season
        self.still = still
        scene.background.contents = UIColor.black
        buildCamera()
        buildLights()
        buildStars()
        buildSun()
        buildJupiter()
        buildSaturn()
        buildEarth()
        buildNoctis(season: season)
        buildDust()
        scene.rootNode.addChildNode(streaks)
        if !still { startLife() }
    }

    // MARK: - Where things go

    /// A point `depth` cm in front of the camera that lands at (`fx`, `fy`) of the screen (0...1 from the top left).
    private static func place(_ fx: Float, _ fy: Float, depth: Float, aspect: Float = 0.46) -> SCNVector3 {
        let h = 2 * depth * tan(fov / 2 * .pi / 180), w = h * aspect
        return SCNVector3((fx - 0.5) * w, cameraY + (0.5 - fy) * h, cameraZ - depth)
    }

    private func buildCamera() {
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(Self.fov)
        cam.projectionDirection = .vertical
        cam.zNear = 1
        cam.zFar = 6000
        cam.wantsHDR = true
        // Bloom only for the Sun and the brightest stars: NOCTIS itself must never glow.
        cam.bloomIntensity = 0.4
        cam.bloomThreshold = 1.2
        cam.bloomBlurRadius = 12
        cam.vignettingIntensity = 0.35
        cam.vignettingPower = 0.6
        camera.camera = cam
        camera.position = SCNVector3(0, Self.cameraY, Self.cameraZ)
        scene.rootNode.addChildNode(camera)
    }

    // MARK: - Light

    private func buildLights() {
        // The Sun, up on the right: warm, hard, the only real light.
        let key = SCNLight()
        key.type = .directional
        key.color = UIColor(red: 1, green: 0.95, blue: 0.86, alpha: 1)
        key.intensity = 950
        let keyNode = SCNNode()
        keyNode.light = key
        keyNode.position = SCNVector3(60, 55, 40)
        keyNode.look(at: SCNVector3(0, 4, 0))
        scene.rootNode.addChildNode(keyNode)

        // Jupiter's glow on the right: a faint orange bounce.
        let bounce = SCNLight()
        bounce.type = .directional
        bounce.color = UIColor(red: 1, green: 0.7, blue: 0.45, alpha: 1)
        bounce.intensity = 260
        let bounceNode = SCNNode()
        bounceNode.light = bounce
        bounceNode.position = SCNVector3(70, -10, 10)
        bounceNode.look(at: SCNVector3(0, 4, 0))
        scene.rootNode.addChildNode(bounceNode)

        // A cool rim from behind, so the dark side of NOCTIS has an edge against the black.
        let rim = SCNLight()
        rim.type = .directional
        rim.color = UIColor(red: 0.55, green: 0.65, blue: 1, alpha: 1)
        rim.intensity = 520
        let rimNode = SCNNode()
        rimNode.light = rim
        rimNode.position = SCNVector3(-40, 20, -60)
        rimNode.look(at: SCNVector3(0, 4, 0))
        scene.rootNode.addChildNode(rimNode)

        let ambient = SCNLight()
        ambient.type = .ambient
        ambient.color = UIColor(red: 0.3, green: 0.34, blue: 0.5, alpha: 1)
        ambient.intensity = 70
        let ambientNode = SCNNode()
        ambientNode.light = ambient
        scene.rootNode.addChildNode(ambientNode)
        scene.lightingEnvironment.contents = NoctisScene.roomImage
        scene.lightingEnvironment.intensity = 0.12
    }

    // MARK: - The stars

    private func buildStars() {
        let sphere = SCNSphere(radius: 4000)
        sphere.segmentCount = 96
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = SpaceArt.starMap
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(-1, 1, 1)
        m.diffuse.wrapS = .repeat
        m.cullMode = .front
        m.writesToDepthBuffer = false
        sphere.materials = [m]
        stars.geometry = sphere
        stars.eulerAngles = SCNVector3(0.35, 2.2, 0.2)
        stars.renderingOrder = -100
        scene.rootNode.addChildNode(stars)
        // Sharp stars, drawn as points a pixel or two across whatever the screen: many faint, a few bright.
        for (count, size, bright, seed) in [(1800, 1.2, 0.55, UInt64(3)), (420, 2.0, 0.8, 5), (70, 3.0, 1.0, 9)] {
            let node = SCNNode(geometry: Self.pointStars(count: count, size: CGFloat(size), brightness: Float(bright), seed: seed))
            node.renderingOrder = -98
            stars.addChildNode(node)
        }
        scene.rootNode.addChildNode(glints)
        // A handful of bright stars that twinkle, in front of the map.
        var r = Seeded(91)
        for _ in 0..<12 {
            let p = Self.place(Float(r.next()), Float(pow(r.next(), 1.2) * 0.95), depth: 3000)
            let size = CGFloat(r.range(4, 10))
            let glint = SCNNode(geometry: SCNPlane(width: size, height: size))
            let gm = SCNMaterial()
            gm.lightingModel = .constant
            gm.diffuse.contents = SpaceArt.glint(warm: r.next() > 0.7)
            gm.blendMode = .add
            gm.writesToDepthBuffer = false
            glint.geometry?.materials = [gm]
            glint.position = p
            glint.renderingOrder = -90
            glint.constraints = [SCNBillboardConstraint()]
            if !still {
                let low = CGFloat(r.range(0.35, 0.7))
                let speed = r.range(0.8, 2.6)
                glint.runAction(.repeatForever(.sequence([.fadeOpacity(to: low, duration: speed), .fadeOpacity(to: 1, duration: speed * 0.8)])))
            }
            glints.addChildNode(glint)
        }
    }

    /// `count` stars on a big sphere round the camera, as points `size` pixels across, coloured like real stars.
    private static func pointStars(count: Int, size: CGFloat, brightness: Float, seed: UInt64) -> SCNGeometry {
        var r = Seeded(seed)
        var positions = [SIMD3<Float>](), colors = [SIMD3<Float>]()
        for _ in 0..<count {
            let z = Float(r.range(-1, 1)), a = Float(r.range(0, 2 * .pi))
            let s = (1 - z * z).squareRoot()
            positions.append(SIMD3(s * cos(a), z, s * sin(a)) * 3500)
            let k = brightness * Float(r.range(0.45, 1))
            let t = r.next()
            let c: SIMD3<Float> = t < 0.12 ? SIMD3(1, 0.78, 0.58) : t > 0.82 ? SIMD3(0.74, 0.84, 1) : SIMD3(1, 1, 1)
            colors.append(c * k)
        }
        func source(_ a: [SIMD3<Float>], _ semantic: SCNGeometrySource.Semantic) -> SCNGeometrySource {
            SCNGeometrySource(data: a.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: semantic, vectorCount: a.count,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0,
                              dataStride: MemoryLayout<SIMD3<Float>>.stride)
        }
        let indices = (0..<UInt32(count)).map { $0 }
        let element = SCNGeometryElement(indices: indices, primitiveType: .point)
        element.pointSize = size
        element.minimumPointScreenSpaceRadius = size / 2
        element.maximumPointScreenSpaceRadius = size / 2
        let g = SCNGeometry(sources: [source(positions, .vertex), source(colors, .color)], elements: [element])
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.white
        m.writesToDepthBuffer = false
        g.materials = [m]
        return g
    }

    // MARK: - The Sun

    private func buildSun() {
        // Just past the right edge, level with the clock: its glow reaches in, its glare stays off the words.
        sun.position = Self.place(1.06, 0.2, depth: 1600)
        let disc = SCNNode(geometry: SCNSphere(radius: 26))
        let dm = SCNMaterial()
        dm.lightingModel = .constant
        dm.diffuse.contents = SpaceArt.sunSurface
        dm.emission.contents = UIColor(red: 1, green: 0.96, blue: 0.84, alpha: 1)
        dm.emission.intensity = 1.6
        disc.geometry?.materials = [dm]
        sun.addChildNode(disc)
        // Corona and glare: soft sprites, bigger and fainter, and a thin flare streak across.
        for (size, image, alpha) in [(150.0, SpaceArt.glow(r: 1, g: 0.93, b: 0.75), 0.9), (420.0, SpaceArt.glow(r: 1, g: 0.75, b: 0.45), 0.32),
                                     (1100.0, SpaceArt.glow(r: 0.95, g: 0.6, b: 0.35), 0.12)] {
            let plane = SCNNode(geometry: SCNPlane(width: size, height: size))
            let m = SCNMaterial()
            m.lightingModel = .constant
            m.diffuse.contents = image
            m.blendMode = .add
            m.writesToDepthBuffer = false
            m.readsFromDepthBuffer = false
            plane.geometry?.materials = [m]
            plane.opacity = CGFloat(alpha)
            plane.constraints = [SCNBillboardConstraint()]
            plane.renderingOrder = 10
            sun.addChildNode(plane)
            if !still && size == 420 {
                plane.runAction(.repeatForever(.sequence([.scale(to: 1.06, duration: 3.2), .scale(to: 0.97, duration: 2.8)])))
            }
        }
        scene.rootNode.addChildNode(sun)
    }

    // MARK: - Jupiter

    private func buildJupiter() {
        // Half off the right edge, beside NOCTIS, between the clock and the button: never behind words.
        jupiter.position = Self.place(0.97, 0.66, depth: 1250)
        jupiter.eulerAngles = SCNVector3(0.05, 0, 0.055)
        let ball = SCNSphere(radius: 46)
        ball.segmentCount = 128
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = SpaceArt.jupiterSurface
        m.roughness.contents = 0.9
        m.metalness.contents = 0
        ball.materials = [m]
        jupiterSpin.geometry = ball
        jupiterSpin.eulerAngles.y = 2.4
        jupiter.addChildNode(jupiterSpin)
        jupiter.addChildNode(Self.atmosphere(radius: 46 * 1.025, color: (1, 0.85, 0.65), power: 4, strength: 0.9))
        // The four big moons, small and bright, going round.
        let moons: [(r: CGFloat, d: Float, color: UIColor, period: Double, phase: Float)] = [
            (1.5, 72, UIColor(red: 0.95, green: 0.86, blue: 0.45, alpha: 1), 60, 0.4),
            (1.3, 96, UIColor(red: 0.92, green: 0.9, blue: 0.85, alpha: 1), 90, 2.1),
            (2.1, 128, UIColor(red: 0.72, green: 0.68, blue: 0.62, alpha: 1), 140, 4.2),
            (1.9, 170, UIColor(red: 0.5, green: 0.46, blue: 0.42, alpha: 1), 220, 5.4),
        ]
        for moon in moons {
            let orbit = SCNNode()
            orbit.eulerAngles = SCNVector3(0.12, moon.phase, 0)
            let body = SCNNode(geometry: SCNSphere(radius: moon.r))
            body.geometry?.materials = [PropMaterial.pbr(moon.color, roughness: 1)]
            body.position = SCNVector3(moon.d, 0, 0)
            orbit.addChildNode(body)
            jupiter.addChildNode(orbit)
            if !still { orbit.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: moon.period))) }
        }
        if !still { jupiterSpin.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 420))) }
        scene.rootNode.addChildNode(jupiter)
    }

    // MARK: - Saturn

    private func buildSaturn() {
        // Small, far off on the left, level with NOCTIS.
        saturn.position = Self.place(0.1, 0.36, depth: 2300)
        saturn.eulerAngles = SCNVector3(0.42, 0.3, -0.38)
        let ball = SCNSphere(radius: 14)
        ball.segmentCount = 96
        ball.materials = [{
            let m = PropMaterial.pbr(.white, roughness: 0.95)
            m.diffuse.contents = SpaceArt.saturnSurface
            return m
        }()]
        saturn.addChildNode(SCNNode(geometry: ball))
        let rings = SCNNode(geometry: SCNPlane(width: 70, height: 70))
        let rm = SCNMaterial()
        rm.lightingModel = .lambert
        rm.diffuse.contents = SpaceArt.saturnRings
        rm.isDoubleSided = true
        rm.writesToDepthBuffer = true
        rm.transparencyMode = .aOne
        rings.geometry?.materials = [rm]
        rings.eulerAngles.x = -.pi / 2
        saturn.addChildNode(rings)
        scene.rootNode.addChildNode(saturn)
    }

    // MARK: - The Earth, left behind

    private func buildEarth() {
        earth.position = SCNVector3(-40, -330, -260)
        let ball = SCNSphere(radius: 300)
        ball.segmentCount = 144
        let m = PropMaterial.pbr(.white, roughness: 0.7)
        m.diffuse.contents = SpaceArt.earthSurface
        m.specular.contents = UIColor(white: 0.4, alpha: 1)
        ball.materials = [m]
        earthTurn.geometry = ball
        earth.addChildNode(earthTurn)
        let cloudBall = SCNSphere(radius: 302)
        cloudBall.segmentCount = 144
        let cm = SCNMaterial()
        cm.lightingModel = .lambert
        cm.diffuse.contents = SpaceArt.earthClouds
        cm.transparencyMode = .aOne
        cm.writesToDepthBuffer = false
        cloudBall.materials = [cm]
        let cloudNode = SCNNode(geometry: cloudBall)
        earthTurn.addChildNode(cloudNode)
        earth.addChildNode(Self.atmosphere(radius: 312, color: (0.35, 0.62, 1), power: 2.6, strength: 1.6))
        earthTurn.eulerAngles = SCNVector3(0.3, 1.2, 0)
        if !still { cloudNode.runAction(.repeatForever(.rotateBy(x: 0, y: .pi * 2, z: 0, duration: 900))) }
        earth.opacity = 0
        scene.rootNode.addChildNode(earth)
    }

    /// A thin bright edge of air round a planet: a slightly bigger sphere that only shows where it is seen side-on.
    private static func atmosphere(radius: CGFloat, color: (Double, Double, Double), power: Double, strength: Double) -> SCNNode {
        let shell = SCNSphere(radius: radius)
        shell.segmentCount = 96
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.blendMode = .add
        m.writesToDepthBuffer = false
        m.shaderModifiers = [.fragment: """
            float rim = 1.0 - saturate(dot(normalize(_surface.view), normalize(_surface.normal)));
            float glow = pow(rim, \(power)) * \(strength);
            _output.color = float4(float3(\(color.0), \(color.1), \(color.2)) * glow, glow);
            """]
        shell.materials = [m]
        let node = SCNNode(geometry: shell)
        node.renderingOrder = 5
        return node
    }

    // MARK: - NOCTIS

    private func buildNoctis(season: NoctisSeason) {
        // Its own copy of the case and paint: the home page's NOCTIS may be red with anger, this one is calm.
        let geometry = NoctisScene.printedCase.copy() as! SCNGeometry
        geometry.materials = geometry.materials.map { m in
            let copy = m.copy() as! SCNMaterial
            copy.multiply.contents = UIColor.white
            copy.emission.contents = UIColor.black
            return copy
        }
        let shell = SCNNode(geometry: geometry)
        noctis.addChildNode(shell)
        let front = SCNNode()
        front.position = SCNVector3(0, NoctisScene.windowY, NoctisScene.windowZ)
        front.eulerAngles.x = -Float.pi / 18
        let screen = SCNPlane(width: 8.4, height: 8.27)
        screen.cornerRadius = 0.12
        screen.materials = [NoctisScene.glass()]
        front.addChildNode(SCNNode(geometry: screen))
        eyes.position = SCNVector3(0, NoctisScene.eyeY, NoctisScene.eyeZ)
        eyes.addChildNode(NoctisScene.face(for: still ? .closed : .sleepy))
        front.addChildNode(eyes)
        noctis.addChildNode(front)
        if let hat = NoctisProps.build(season).worn {
            noctis.addChildNode(hat)
            hatLift = 2.3
        }
        // Turned a little, as on its sill, and floating about its middle.
        noctis.position = SCNVector3(0, -4.6, 0.92)
        float.addChildNode(noctis)
        float.position = SCNVector3(0, 4.6, 0)
        float.eulerAngles = SCNVector3(0.06, NoctisScene.restAngle * 0.7, 0.05)
        scene.rootNode.addChildNode(float)
    }

    private func buildDust() {
        let s = SCNParticleSystem()
        s.particleImage = NoctisSteam.puff
        s.birthRate = still ? 0 : 5
        s.particleLifeSpan = 14
        s.particleVelocity = 0.6
        s.particleVelocityVariation = 0.4
        s.spreadingAngle = 180
        s.particleSize = 0.07
        s.particleSizeVariation = 0.05
        s.particleColor = UIColor(white: 1, alpha: 0.7)
        s.blendMode = .additive
        s.isLightingEnabled = false
        s.emitterShape = SCNBox(width: 60, height: 50, length: 50, chamferRadius: 0)
        s.birthLocation = .volume
        s.warmupDuration = 14
        let fade = CAKeyframeAnimation()
        fade.values = [0, 1, 1, 0]
        fade.keyTimes = [0, 0.2, 0.8, 1]
        s.propertyControllers = [.opacity: SCNParticlePropertyController(animation: fade)]
        let node = SCNNode()
        node.position = SCNVector3(0, 6, 10)
        node.addParticleSystem(s)
        scene.rootNode.addChildNode(node)

        // The clouds NOCTIS rises through at the start: big soft puffs rushing down past the camera.
        let c = SCNParticleSystem()
        c.particleImage = SpaceArt.cloudPuff
        c.birthRate = 0
        c.particleLifeSpan = 0.9
        c.particleVelocity = 160
        c.emittingDirection = SCNVector3(0, -1, 0)
        c.spreadingAngle = 4
        c.particleSize = 16
        c.particleSizeVariation = 8
        c.particleColor = UIColor(white: 1, alpha: 0.55)
        c.blendMode = .alpha
        c.isLightingEnabled = false
        c.emitterShape = SCNBox(width: 90, height: 2, length: 50, chamferRadius: 0)
        c.birthLocation = .volume
        let cloudNode = SCNNode()
        cloudNode.position = SCNVector3(0, 52, -12)
        cloudNode.addParticleSystem(c)
        scene.rootNode.addChildNode(cloudNode)
        clouds = c
    }

    // MARK: - Where NOCTIS is drawn

    private static var tanHalf: Float { tan(fov / 2 * .pi / 180) }

    /// The point `d` cm in front of the camera that is drawn at `p` on the screen.
    private func point(_ p: CGPoint, distance d: Float) -> SCNVector3 {
        let H = Float(screen.height), W = Float(screen.width), half = d * Self.tanHalf
        return SCNVector3((Float(p.x) / W - 0.5) * 2 * half * W / H, Self.cameraY + (0.5 - Float(p.y) / H) * 2 * half,
                          Self.cameraZ - d)
    }

    /// How far from the camera a centimetre is drawn `ppcm` points tall.
    private func distance(ppcm: Float) -> Float { Float(screen.height) / (2 * Self.tanHalf * max(ppcm, 1)) }

    /// The night screen's size and the gap it leaves for NOCTIS, both in screen points.
    func layout(screen size: CGSize, gap: CGRect) {
        guard size.height > 100, gap.height > 20 else { return }
        screen = size
        let seen: Float = 9.2 + hatLift * 2
        let ppcm = Float(gap.height) * 0.9 / seen
        var p = point(CGPoint(x: gap.midX, y: gap.midY), distance: distance(ppcm: ppcm))
        p.y -= hatLift
        rest = p
        if settled || still { float.position = rest }
    }

    // MARK: - Arriving

    /// The trip up. NOCTIS starts exactly where the home page left it, hovering over where its sill was, in front of the
    /// same sky. Then it shoots up: the sky falls away below, clouds rush past, the Earth's curve drops out of sight, the
    /// stars come out, and it slows, drifts to its place between the planets and falls asleep. `from` is the home page's
    /// spot, or nil to rise in from below.
    func arrive(from home: NoctisScene.Spot?, sky: UIImage?) {
        guard !still else { arrived(); return }
        settled = false
        let start: SCNVector3
        if let home {
            start = point(home.centre, distance: distance(ppcm: Float(home.pointsPerCentimetre)))
        } else {
            start = SCNVector3(rest.x, rest.y - 30, rest.z)
        }
        float.position = start
        // The home camera looks down a little on a NOCTIS turned to the side: start in the same pose.
        float.eulerAngles = SCNVector3(0.14, NoctisScene.restAngle, 0)
        setEyes(.happy)

        // 1. Hold for the cross-fade from the home page (0.45 s), then the boost.
        let boostAt = 0.45, boost = 1.7
        let high = SCNVector3(start.x * 0.5 + rest.x * 0.5, max(start.y, rest.y) + 3.2, start.z * 0.6 + rest.z * 0.4)
        let up = SCNAction.move(to: high, duration: boost)
        up.timingMode = .easeInEaseOut
        let stretch = SCNAction.sequence([.scale(to: 1, duration: 0), .customAction(duration: boost) { node, elapsed in
            let t = Float(elapsed / CGFloat(boost))
            let k = sin(t * .pi) * 0.05
            node.scale = SCNVector3(1 - k * 0.5, 1 + k, 1 - k * 0.5)
        }, .scale(to: 1, duration: 0.1)])
        // 2. Then it slows, turns to face the stars and drifts to its place.
        let settle = SCNAction.move(to: rest, duration: 2.2)
        settle.timingMode = .easeInEaseOut
        let turn = SCNAction.rotateTo(x: 0.06, y: CGFloat(NoctisScene.restAngle * 0.7), z: 0.05, duration: 2.6, usesShortestUnitArc: true)
        turn.timingMode = .easeInEaseOut
        float.runAction(.sequence([.wait(duration: boostAt), .group([up, .sequence([.wait(duration: boost * 0.5), turn])]), settle])) {
            [weak self] in DispatchQueue.main.async { self?.settled = true; self?.startFloating() }
        }
        noctis.runAction(.sequence([.wait(duration: boostAt), stretch]))

        // The home sky, far behind, falls away and fades as NOCTIS climbs.
        if let sky { showBackdrop(sky, boostAt: boostAt, boost: boost) }
        // Clouds and thin streaks of air rush down past NOCTIS during the boost.
        rush(clouds: clouds, from: boostAt + 0.1, for: 1.1, rate: 110)
        startStreaks(at: boostAt + 0.2, for: 1.4, near: start)

        // The Earth's curve shows below for a moment, then drops away.
        earth.position = SCNVector3(-40, -270, -260)
        earth.opacity = 0
        let earthAway = SCNAction.move(to: SCNVector3(-40, -620, -360), duration: 3.4)
        earthAway.timingMode = .easeIn
        earth.runAction(.sequence([.wait(duration: boostAt + 0.7), .group([.fadeIn(duration: 0.5), earthAway,
                                   .sequence([.wait(duration: 2.2), .fadeOut(duration: 1.0)])])]))

        // Stars, then the Sun and the planets, come out as the air thins.
        for (node, delay) in [(stars, 1.1), (glints, 1.4), (sun, 1.8), (jupiter, 2.0), (saturn, 2.3)] {
            node.opacity = 0
            node.runAction(.sequence([.wait(duration: delay), .fadeIn(duration: 1.4)]))
        }
        let jupiterRest = jupiter.position
        jupiter.position.y -= 60
        let jupiterUp = SCNAction.move(to: jupiterRest, duration: 3.6)
        jupiterUp.timingMode = .easeOut
        jupiter.runAction(.sequence([.wait(duration: 1.6), jupiterUp]))

        // Eyes: happy on the sill, wide at the stars, then sleepy, then shut.
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.3) { [weak self] in self?.setEyes(.open) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 3.6) { [weak self] in self?.setEyes(.sleepy) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5.0) { [weak self] in self?.setEyes(.closed) }
    }

    /// No trip: already up there (a night that started a while ago, or opened again).
    func arrived() {
        float.position = rest
        float.eulerAngles = SCNVector3(0.06, NoctisScene.restAngle * 0.7, 0.05)
        settled = true
        setEyes(.closed)
        startFloating()
    }

    private func showBackdrop(_ sky: UIImage, boostAt: TimeInterval, boost: TimeInterval) {
        let depth: Float = 2400
        let h = CGFloat(2 * depth * Self.tanHalf)
        let w = h * screen.width / max(screen.height, 1)
        let plane = SCNPlane(width: w * 1.02, height: h * 1.02)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = sky
        m.writesToDepthBuffer = false
        plane.materials = [m]
        backdrop.geometry = plane
        backdrop.position = SCNVector3(0, Self.cameraY, Self.cameraZ - depth)
        backdrop.renderingOrder = -95
        backdrop.opacity = 1
        if backdrop.parent == nil { scene.rootNode.addChildNode(backdrop) }
        let fall = SCNAction.moveBy(x: 0, y: -h * 0.85, z: 0, duration: boost + 0.4)
        fall.timingMode = .easeIn
        backdrop.runAction(.sequence([.wait(duration: boostAt), .group([fall, .sequence([.wait(duration: boost * 0.35),
                                      .fadeOut(duration: boost * 0.8)])]), .removeFromParentNode()]))
    }

    private func rush(clouds: SCNParticleSystem?, from: TimeInterval, for length: TimeInterval, rate: CGFloat) {
        DispatchQueue.main.asyncAfter(deadline: .now() + from) { clouds?.birthRate = rate }
        DispatchQueue.main.asyncAfter(deadline: .now() + from + length) { clouds?.birthRate = 0 }
    }

    /// Long thin lines of light racing down past NOCTIS: the feeling of speed.
    private func startStreaks(at: TimeInterval, for length: TimeInterval, near start: SCNVector3) {
        let s = SCNParticleSystem()
        s.particleImage = SpaceArt.streak
        s.birthRate = 0
        s.particleLifeSpan = 0.5
        s.particleVelocity = 260
        s.emittingDirection = SCNVector3(0, -1, 0)
        s.spreadingAngle = 1
        s.particleSize = 0.18
        s.stretchFactor = 0.06
        s.particleColor = UIColor(red: 0.8, green: 0.88, blue: 1, alpha: 0.55)
        s.blendMode = .additive
        s.isLightingEnabled = false
        s.emitterShape = SCNBox(width: 70, height: 1, length: 30, chamferRadius: 0)
        s.birthLocation = .volume
        streakRush.position = SCNVector3(start.x, start.y + 40, start.z)
        streakRush.removeAllParticleSystems()
        streakRush.addParticleSystem(s)
        if streakRush.parent == nil { scene.rootNode.addChildNode(streakRush) }
        DispatchQueue.main.asyncAfter(deadline: .now() + at) { s.birthRate = 70 }
        DispatchQueue.main.asyncAfter(deadline: .now() + at + length) { s.birthRate = 0 }
    }

    private func setEyes(_ mood: StageMood) {
        let next = NoctisScene.face(for: mood)
        eyes.childNodes.forEach { old in old.runAction(.sequence([.fadeOut(duration: 0.25), .removeFromParentNode()])) }
        next.opacity = 0
        eyes.addChildNode(next)
        next.runAction(.fadeIn(duration: 0.3))
    }

    private var floating = false

    private func startFloating() {
        guard !still, !floating else { return }
        floating = true
        let up = SCNAction.moveBy(x: 0, y: 0.7, z: 0, duration: 3.2)
        up.timingMode = .easeInEaseOut
        noctis.runAction(.repeatForever(.sequence([up, up.reversed()])))
        let sway = SCNAction.rotateBy(x: 0.04, y: 0.22, z: -0.06, duration: 7)
        sway.timingMode = .easeInEaseOut
        float.runAction(.repeatForever(.sequence([sway, sway.reversed()])))
    }

    // MARK: - Life

    private func startLife() {
        // A shooting star every few seconds, now and then two together.
        scene.rootNode.runAction(.repeatForever(.sequence([.wait(duration: 5, withRange: 6), .run { [weak self] _ in
            DispatchQueue.main.async {
                self?.shootingStar()
                if Int.random(in: 0..<4) == 0 {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { self?.shootingStar() }
                }
            }
        }])), forKey: "streaks")
        // Little z's floating up from a sleeping NOCTIS.
        scene.rootNode.runAction(.repeatForever(.sequence([.wait(duration: 6.5, withRange: 3), .run { [weak self] _ in
            DispatchQueue.main.async { self?.snore() }
        }])), forKey: "snore")
    }

    private func shootingStar() {
        let depth = Float.random(in: 500...900)
        let start = Self.place(Float.random(in: 0.15...1.0), Float.random(in: 0.02...0.45), depth: depth)
        let length = CGFloat(depth) * CGFloat.random(in: 0.16...0.28)
        let streak = SCNNode(geometry: SCNPlane(width: CGFloat(depth) * 0.0035, height: length))
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = SpaceArt.streak
        m.blendMode = .add
        m.writesToDepthBuffer = false
        streak.geometry?.materials = [m]
        let angle = Float.random(in: 0.5...0.95) * (Bool.random() ? 1 : -1)
        streak.eulerAngles.z = angle + .pi / 2
        streak.position = start
        streak.opacity = 0
        streak.renderingOrder = -50
        streaks.addChildNode(streak)
        let travel = CGFloat(depth) * CGFloat.random(in: 0.25...0.45)
        let dx = -cos(CGFloat(angle)) * travel * (angle > 0 ? 1 : -1), dy = -sin(abs(CGFloat(angle))) * travel
        let move = SCNAction.moveBy(x: dx, y: dy, z: 0, duration: 0.85)
        move.timingMode = .easeIn
        streak.runAction(.sequence([.group([move, .sequence([.fadeIn(duration: 0.15), .wait(duration: 0.4), .fadeOut(duration: 0.3)])]),
                                    .removeFromParentNode()]))
    }

    private func snore() {
        guard floating else { return }
        let text = SCNText(string: "z", extrusionDepth: 0)
        text.font = UIFont(name: "Sora-Light", size: 2.4) ?? .systemFont(ofSize: 2.4, weight: .light)
        text.flatness = 0.05
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(red: 1, green: 0.86, blue: 0.7, alpha: 1)
        m.writesToDepthBuffer = false
        text.materials = [m]
        let z = SCNNode(geometry: text)
        z.position = SCNVector3(rest.x + 3.4, rest.y + 5.4 + hatLift * 1.6, rest.z + 1.5)
        z.scale = SCNVector3(0.5, 0.5, 0.5)
        z.opacity = 0
        scene.rootNode.addChildNode(z)
        let drift = SCNAction.moveBy(x: 3.2, y: 6.5, z: 0, duration: 3.6)
        drift.timingMode = .easeOut
        let wobble = SCNAction.sequence([.rotateBy(x: 0, y: 0, z: 0.3, duration: 1.2), .rotateBy(x: 0, y: 0, z: -0.5, duration: 1.4)])
        z.runAction(.sequence([.group([drift, wobble, .scale(to: 1.15, duration: 3.6),
                                       .sequence([.fadeOpacity(to: 0.9, duration: 0.5), .wait(duration: 2.1), .fadeOut(duration: 1)])]),
                               .removeFromParentNode()]))
    }
}

/// The SceneKit view for the night: black behind, the space scene in it.
struct SpaceNightView: UIViewRepresentable {
    let space: SpaceNight
    /// False while the screen has dimmed: nothing needs drawing that fast in the dark.
    var lively = true

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .black
        view.antialiasingMode = .multisampling4X
        view.scene = space.scene
        view.pointOfView = space.camera
        view.isPlaying = true
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        view.preferredFramesPerSecond = lively ? 60 : 20
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}

// MARK: - Pictures for space

/// The textures, drawn once and kept: the star map, the planets' skins, the glows.
enum SpaceArt {
    /// The debug build (the screenshot tests) draws smaller textures: unoptimised code would take far too long.
    #if DEBUG
    static let detail = 0.35
    #else
    static let detail = 1.0
    #endif

    /// Draws everything ahead of time, off the main thread, so the night starts without a stutter.
    static func preload() {
        _ = starMap; _ = jupiterSurface; _ = saturnSurface; _ = saturnRings; _ = earthSurface; _ = earthClouds
        _ = flare; _ = streak; _ = cloudPuff; _ = sunSurface
        _ = PropMaterial.fabricNormal; _ = PropMaterial.furNormal; _ = PropMaterial.skinNormal
    }

    private static func image(_ w: Int, _ h: Int, opaque: Bool = true, draw: (CGContext) -> Void) -> UIImage {
        PropMaterial.image(CGSize(width: w, height: h), opaque: opaque, draw: draw)
    }

    /// The whole sky, wrapped round a sphere: thousands of stars in their colours, the Milky Way with its dark dust lanes, a
    /// faint pink and teal nebula, and the smudge of the Andromeda galaxy.
    static let starMap: UIImage = image(Int(4096 * detail), Int(2048 * detail)) { c in
        let k = detail
        c.scaleBy(x: k, y: k)
        let w = 4096.0, h = 2048.0
        c.setFillColor(UIColor(red: 0.004, green: 0.006, blue: 0.016, alpha: 1).cgColor)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        var r = Seeded(2026)
        // The band of the Milky Way: a wavy strip across the map.
        func bandY(_ x: Double) -> Double { h * 0.5 + sin(x / w * 2 * .pi) * h * 0.22 + sin(x / w * 6 * .pi + 1) * h * 0.03 }
        func glow(_ x: Double, _ y: Double, _ rad: Double, _ color: UIColor, _ alpha: Double) {
            let colors = [color.withAlphaComponent(alpha).cgColor, color.withAlphaComponent(0).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: rad, options: [])
        }
        for _ in 0..<520 {
            let x = r.next() * w
            let y = bandY(x) + (r.next() - 0.5) * h * 0.16 * (0.5 + r.next())
            let warm = r.next()
            let color = warm > 0.7 ? UIColor(red: 1, green: 0.85, blue: 0.7, alpha: 1)
                : warm > 0.35 ? UIColor(red: 0.75, green: 0.8, blue: 1, alpha: 1) : UIColor(red: 0.9, green: 0.9, blue: 1, alpha: 1)
            glow(x, y, 40 + r.next() * 120, color, 0.05 + r.next() * 0.05)
        }
        // The galactic core: brighter and warmer in one place.
        for _ in 0..<60 {
            let x = w * 0.62 + (r.next() - 0.5) * 420, y = bandY(w * 0.62) + (r.next() - 0.5) * 160
            glow(x, y, 60 + r.next() * 140, UIColor(red: 1, green: 0.86, blue: 0.68, alpha: 1), 0.06 + r.next() * 0.06)
        }
        // Dust lanes: dark wisps along the band.
        for _ in 0..<260 {
            let x = r.next() * w
            let y = bandY(x) + (r.next() - 0.5) * h * 0.05
            glow(x, y, 20 + r.next() * 70, UIColor(red: 0.004, green: 0.004, blue: 0.01, alpha: 1), 0.35 + r.next() * 0.35)
        }
        // A nebula, far from the band: pink and teal veils.
        for _ in 0..<40 {
            let x = w * 0.2 + (r.next() - 0.5) * 300, y = h * 0.28 + (r.next() - 0.5) * 200
            glow(x, y, 40 + r.next() * 110, r.next() > 0.5 ? UIColor(red: 1, green: 0.35, blue: 0.6, alpha: 1)
                 : UIColor(red: 0.2, green: 0.8, blue: 0.85, alpha: 1), 0.04 + r.next() * 0.05)
        }
        // Andromeda: a small tilted smudge with a bright middle.
        c.saveGState()
        c.translateBy(x: w * 0.83, y: h * 0.3)
        c.rotate(by: 0.6)
        c.scaleBy(x: 1, y: 0.3)
        glow(0, 0, 70, UIColor(red: 0.9, green: 0.88, blue: 1, alpha: 1), 0.3)
        glow(0, 0, 14, .white, 0.7)
        c.restoreGState()
        // Stars: many faint, fewer bright, crowding the band.
        func star(_ x: Double, _ y: Double, _ size: Double, _ alpha: Double, _ tint: Double) {
            let color: UIColor
            switch tint {
            case ..<0.12: color = UIColor(red: 1, green: 0.72, blue: 0.5, alpha: alpha)
            case ..<0.3: color = UIColor(red: 1, green: 0.92, blue: 0.78, alpha: alpha)
            case ..<0.75: color = UIColor(red: 1, green: 1, blue: 1, alpha: alpha)
            default: color = UIColor(red: 0.72, green: 0.82, blue: 1, alpha: alpha)
            }
            c.setFillColor(color.cgColor)
            c.fillEllipse(in: CGRect(x: x - size / 2, y: y - size / 2, width: size, height: size))
        }
        // Only the faint haze of far stars is painted: the map is seen magnified, so a painted star would be a blob. The
        // stars you pick out one by one are points drawn at screen size (SpaceNight.pointStars).
        for _ in 0..<Int(16000 * k) {
            let x = r.next() * w, y = r.next() * h
            star(x, y, 0.8 + r.next() * 0.9, 0.08 + r.next() * 0.16, r.next())
        }
        for _ in 0..<Int(9000 * k) {
            let x = r.next() * w
            let y = bandY(x) + (r.next() + r.next() + r.next() - 1.5) * h * 0.07
            star(x, y, 0.7 + r.next() * 0.9, 0.1 + r.next() * 0.2, r.next())
        }
    }

    /// A bright star's glint: a round glow with four thin spikes.
    static func glint(warm: Bool) -> UIImage {
        image(128, 128, opaque: false) { c in
            let tone = warm ? UIColor(red: 1, green: 0.88, blue: 0.72, alpha: 1) : UIColor(red: 0.85, green: 0.9, blue: 1, alpha: 1)
            let colors = [UIColor.white.cgColor, tone.withAlphaComponent(0.5).cgColor, tone.withAlphaComponent(0).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.12, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: 64, y: 64), startRadius: 0, endCenter: CGPoint(x: 64, y: 64), endRadius: 30, options: [])
            for vertical in [true, false] {
                let spike = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                       colors: [tone.withAlphaComponent(0).cgColor, UIColor.white.withAlphaComponent(0.85).cgColor,
                                                tone.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 0.5, 1])!
                c.saveGState()
                c.clip(to: vertical ? CGRect(x: 63, y: 0, width: 2, height: 128) : CGRect(x: 0, y: 63, width: 128, height: 2))
                c.drawLinearGradient(spike, start: vertical ? CGPoint(x: 64, y: 0) : CGPoint(x: 0, y: 64),
                                     end: vertical ? CGPoint(x: 64, y: 128) : CGPoint(x: 128, y: 64), options: [])
                c.restoreGState()
            }
        }
    }

    static func glow(r: Double, g: Double, b: Double) -> UIImage {
        image(256, 256, opaque: false) { c in
            let tone = UIColor(red: r, green: g, blue: b, alpha: 1)
            let colors = [tone.withAlphaComponent(1).cgColor, tone.withAlphaComponent(0.35).cgColor, tone.withAlphaComponent(0.08).cgColor,
                          tone.withAlphaComponent(0).cgColor] as CFArray
            let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.15, 0.45, 1])!
            c.drawRadialGradient(gr, startCenter: CGPoint(x: 128, y: 128), startRadius: 0, endCenter: CGPoint(x: 128, y: 128), endRadius: 128,
                                 options: [])
        }
    }

    /// The Sun's long horizontal glare.
    static let flare: UIImage = image(512, 64, opaque: false) { c in
        let tone = UIColor(red: 1, green: 0.85, blue: 0.65, alpha: 1)
        let colors = [tone.withAlphaComponent(0).cgColor, tone.withAlphaComponent(0.7).cgColor, UIColor.white.cgColor,
                      tone.withAlphaComponent(0.7).cgColor, tone.withAlphaComponent(0).cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.4, 0.5, 0.6, 1])!
        c.clip(to: CGRect(x: 0, y: 28, width: 512, height: 8))
        c.drawLinearGradient(g, start: CGPoint(x: 0, y: 32), end: CGPoint(x: 512, y: 32), options: [])
    }

    /// A shooting star: a thin trail, faint at the back and bright at the head.
    static let streak: UIImage = image(16, 512, opaque: false) { c in
        let colors = [UIColor(white: 1, alpha: 0).cgColor, UIColor(red: 0.8, green: 0.88, blue: 1, alpha: 0.5).cgColor,
                      UIColor.white.cgColor] as CFArray
        let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.75, 1])!
        c.drawLinearGradient(g, start: CGPoint(x: 8, y: 0), end: CGPoint(x: 8, y: 512), options: [])
    }

    static let cloudPuff: UIImage = image(128, 128, opaque: false) { c in
        var r = Seeded(4)
        for _ in 0..<14 {
            let x = 30 + r.next() * 68, y = 30 + r.next() * 68, rad = 16 + r.next() * 22
            let colors = [UIColor(white: 1, alpha: 0.5).cgColor, UIColor(white: 1, alpha: 0).cgColor] as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1])!
            c.drawRadialGradient(g, startCenter: CGPoint(x: x, y: y), startRadius: 0, endCenter: CGPoint(x: x, y: y), endRadius: rad, options: [])
        }
    }

    /// The Sun's face: granules, brighter in the middle.
    static let sunSurface: UIImage = image(256, 128) { c in
        c.setFillColor(UIColor(red: 1, green: 0.88, blue: 0.62, alpha: 1).cgColor)
        c.fill(CGRect(x: 0, y: 0, width: 256, height: 128))
        var r = Seeded(12)
        for _ in 0..<1800 {
            let x = r.next() * 256, y = r.next() * 128, s = 1 + r.next() * 3
            c.setFillColor(UIColor(red: 1, green: 0.97, blue: 0.85, alpha: 0.4 + r.next() * 0.4).cgColor)
            c.fillEllipse(in: CGRect(x: x, y: y, width: s, height: s))
        }
    }

    /// Pixel by pixel, a function of where on the globe (longitude 0...1, latitude 1 at the top to -1), into an image. Rows are
    /// worked out on all the phone's cores at once.
    private static func globe(_ w: Int, _ h: Int, alpha: Bool = false, _ color: @escaping (Float, Float) -> SIMD4<Float>) -> UIImage {
        let rows = Rows(count: h)
        DispatchQueue.concurrentPerform(iterations: h) { y in
            let lat = 1 - 2 * (Float(y) + 0.5) / Float(h)
            var row = [UInt8](repeating: 0, count: w * 4)
            for x in 0..<w {
                let c = color((Float(x) + 0.5) / Float(w), lat)
                row[x * 4] = UInt8(max(0, min(255, c.x * 255)))
                row[x * 4 + 1] = UInt8(max(0, min(255, c.y * 255)))
                row[x * 4 + 2] = UInt8(max(0, min(255, c.z * 255)))
                row[x * 4 + 3] = UInt8(max(0, min(255, c.w * 255)))
            }
            rows.write(y, row)
        }
        let data = rows.joined()
        let provider = CGDataProvider(data: Data(data) as CFData)!
        let info = alpha ? CGImageAlphaInfo.premultipliedLast.rawValue : CGImageAlphaInfo.noneSkipLast.rawValue
        let image = CGImage(width: w, height: h, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: w * 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info), provider: provider,
                            decode: nil, shouldInterpolate: true, intent: .defaultIntent)!
        return UIImage(cgImage: image)
    }

    /// Rows written from many threads at once, each to its own slot.
    private final class Rows: @unchecked Sendable {
        private var store: [[UInt8]]
        private let lock = NSLock()
        init(count: Int) { store = Array(repeating: [], count: count) }
        func write(_ y: Int, _ row: [UInt8]) {
            lock.lock()
            store[y] = row
            lock.unlock()
        }
        func joined() -> [UInt8] { store.flatMap { $0 } }
    }

    /// A point on the globe as a unit vector, so the noise wraps round without a seam.
    private static func sphere(_ lon: Float, _ lat: Float) -> SIMD3<Float> {
        let a = lon * 2 * .pi, b = asin(max(-1, min(1, lat)))
        return SIMD3(cos(b) * cos(a), sin(b), cos(b) * sin(a))
    }

    private static func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * max(0, min(1, t)) }

    /// Jupiter: cream zones and brown belts, stirred at their edges, with the Great Red Spot and a few white storms.
    static let jupiterSurface: UIImage = {
        // From the north pole down: (latitude where the band ends, colour).
        let bands: [(Float, SIMD3<Float>)] = [
            (0.82, SIMD3(0.55, 0.55, 0.58)), (0.7, SIMD3(0.66, 0.6, 0.55)), (0.6, SIMD3(0.78, 0.7, 0.6)),
            (0.5, SIMD3(0.62, 0.48, 0.38)), (0.38, SIMD3(0.88, 0.82, 0.72)), (0.27, SIMD3(0.6, 0.42, 0.3)),
            (0.12, SIMD3(0.92, 0.88, 0.8)), (-0.05, SIMD3(0.86, 0.76, 0.62)), (-0.16, SIMD3(0.93, 0.89, 0.81)),
            (-0.3, SIMD3(0.55, 0.37, 0.25)), (-0.42, SIMD3(0.9, 0.84, 0.74)), (-0.52, SIMD3(0.68, 0.54, 0.42)),
            (-0.64, SIMD3(0.8, 0.73, 0.64)), (-0.78, SIMD3(0.64, 0.6, 0.57)), (-1.01, SIMD3(0.52, 0.52, 0.56)),
        ]
        func band(_ lat: Float) -> SIMD3<Float> {
            var previous = bands[0].1
            for (i, b) in bands.enumerated() {
                if lat > b.0 {
                    let top: Float = i == 0 ? 1 : bands[i - 1].0
                    let t = (top - lat) / max(0.001, top - b.0)
                    return mix(previous, b.1, smoothstep(t * 6))
                }
                previous = b.1
            }
            return bands.last!.1
        }
        func smoothstep(_ x: Float) -> Float { let t = max(0, min(1, x)); return t * t * (3 - 2 * t) }
        let spot = (lon: Float(0.3), lat: Float(-0.36))
        let base = globe(Int(1536 * detail), Int(768 * detail)) { lon, lat in
            let p = sphere(lon, lat)
            // Turbulence: the band edges are pushed about, more so near the belts.
            let warp = Noise.fbm(p * SIMD3(6, 22, 6), octaves: 5) * 0.06 + Noise.fbm(p * SIMD3(14, 50, 14), octaves: 3) * 0.02
            var c = band(lat + warp)
            // Fine streaks along the bands.
            c *= 1 + Noise.fbm(p * SIMD3(30, 140, 30), octaves: 3) * 0.12
            // The Great Red Spot: a brick-red oval with a pale collar, the bands bent round it.
            let dx = (lon - spot.lon) * 2.4, dy = (lat - spot.lat) * 5.2
            let d = sqrt(dx * dx + dy * dy)
            if d < 0.22 {
                let swirl = Noise.fbm(SIMD3(dx * 18 + sin(d * 30) * 0.5, dy * 18, 3), octaves: 3) * 0.1
                let inner = SIMD3<Float>(0.72, 0.36, 0.24) * (1 + swirl), collar = SIMD3<Float>(0.95, 0.88, 0.78)
                c = d < 0.13 ? mix(inner, collar, smoothstep((d - 0.08) / 0.05)) : mix(collar, c, smoothstep((d - 0.15) / 0.07))
            }
            // White ovals in the southern belts.
            for k in 0..<5 {
                let ox = Float(k) * 0.19 + 0.08, oy: Float = -0.6
                let ex = (lon - ox) * 9, ey = (lat - oy) * 22
                let e = sqrt(ex * ex + ey * ey)
                if e < 1 { c = mix(SIMD3(0.97, 0.95, 0.9), c, smoothstep((e - 0.5) * 2)) }
            }
            // Polar haze, darker towards the poles.
            c *= 1 - pow(abs(lat), 6) * 0.35
            return SIMD4(c.x, c.y, c.z, 1)
        }
        return base
    }()

    static let saturnSurface: UIImage = globe(512, 256) { lon, lat in
        let p = sphere(lon, lat)
        let bands = 0.5 + 0.5 * sin(lat * 26 + Noise.fbm(p * 8, octaves: 3) * 1.2)
        var c = SIMD3<Float>(0.86, 0.76, 0.56) + SIMD3<Float>(0.08, 0.07, 0.04) * bands
        c *= 1 - pow(abs(lat), 4) * 0.25
        return SIMD4(c.x, c.y, c.z, 1)
    }

    /// Saturn's rings seen from above: the faint C ring, the bright B ring, the dark Cassini gap, the A ring with its thin gap.
    static let saturnRings: UIImage = image(1024, 1024, opaque: false) { c in
        let centre = CGPoint(x: 512, y: 512)
        var r = Seeded(33)
        for i in stride(from: 0.0, to: 512.0, by: 1.0) {
            let f = i / 512   // 0 at the planet's middle, 1 at the outer edge of the picture
            var alpha = 0.0, light = 0.85
            switch f {
            case 0.44..<0.55: alpha = 0.22; light = 0.7
            case 0.55..<0.76: alpha = 0.85; light = 0.96
            case 0.76..<0.8: alpha = 0.06
            case 0.8..<0.93: alpha = 0.62; light = 0.88
            case 0.93..<0.935: alpha = 0.05
            case 0.935..<0.97: alpha = 0.5; light = 0.84
            default: alpha = 0
            }
            alpha *= 0.82 + r.next() * 0.3
            let color = UIColor(red: light, green: light * 0.9, blue: light * 0.76, alpha: min(1, alpha))
            c.setStrokeColor(color.cgColor)
            c.setLineWidth(1.4)
            c.strokeEllipse(in: CGRect(x: centre.x - i, y: centre.y - i, width: i * 2, height: i * 2))
        }
    }

    /// The Earth: deep blue seas, green and sandy land, white ice at the poles.
    static let earthSurface: UIImage = globe(Int(1536 * detail), Int(768 * detail)) { lon, lat in
        let p = sphere(lon, lat)
        let height = Noise.fbm(p * 2.2, octaves: 6) + Noise.fbm(p * 7, octaves: 3) * 0.25
        var c: SIMD3<Float>
        if height > 0.04 {
            let dry = Noise.fbm(p * 5 + 9, octaves: 4) + 0.5 - abs(lat) * 0.4
            c = mix(SIMD3(0.16, 0.32, 0.12), SIMD3(0.62, 0.52, 0.34), dry)
            c = mix(c, SIMD3(0.42, 0.38, 0.3), (height - 0.15) * 4)
        } else {
            c = mix(SIMD3(0.02, 0.08, 0.24), SIMD3(0.06, 0.24, 0.42), (height + 0.25) * 3)
        }
        if abs(lat) > 0.86 + Noise.fbm(p * 6, octaves: 3) * 0.1 { c = SIMD3(0.92, 0.95, 0.98) }
        return SIMD4(c.x, c.y, c.z, 1)
    }

    static let earthClouds: UIImage = globe(Int(1536 * detail), Int(768 * detail), alpha: true) { lon, lat in
        let p = sphere(lon, lat)
        let swirl = Noise.fbm(p * SIMD3(3, 6, 3) + Noise.fbm(p * 4, octaves: 3) * 1.5, octaves: 6)
        let a = max(0, min(1, (swirl + 0.04) * 3.2)) * 0.9
        return SIMD4(a, a, a, a)
    }
}
