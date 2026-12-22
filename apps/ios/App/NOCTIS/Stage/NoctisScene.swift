import SceneKit
import SwiftUI
import UIKit
import NoctisCore

/// What NOCTIS's eyes do on a page. The shapes are the device's own (noctis-os `face_set_mood`): upright capsules, happy
/// arcs, sleepy half-open ovals, a closed line.
enum StageMood: Equatable {
    case open
    /// Open, looking that way: x right, y up, each from -1 to 1.
    case look(x: Double, y: Double)
    case happy, sleepy, closed, surprised, sad
    /// Cross, from 0 (a little put out) to 1 (furious): the tops of the eyes slope down towards the middle.
    case cross(Double)
}

/// NOCTIS in 3D, on a floor of black glass in a dark studio: one scene shared by every page, so it keeps its pose from page to
/// page. One lamp lights it, and the lamp stands where the sun or the moon is, so the light travels round it as time does.
/// Centimetres. Print dimensions guide the silhouette, with softened edges for the small display.
@MainActor
final class NoctisScene {
    static let shared = NoctisScene()

    let scene = SCNScene()
    let camera = SCNNode()

    // The device
    private static let W: CGFloat = 9.1, H: CGFloat = 9.19, FD: CGFloat = 3.35
    private static let RW: CGFloat = 8.65, RD: CGFloat = 5.16
    /// The screen's glass.
    private static let SW: CGFloat = 8.30, SH: CGFloat = 8.17
    /// The pose NOCTIS rests in: turned a little so its right side, with the vents, shows.
    static let restAngle: Float = -0.5

    /// Follows the phone's tilt a little; NOCTIS turns inside it.
    private let sway = SCNNode()
    private let spin = SCNNode()
    private let body = SCNNode()
    private let front = SCNNode()
    private let eyes = SCNNode()
    private var face: SCNNode?
    private var mood: StageMood?

    // The light
    private let key = SCNNode()
    private let fill = SCNNode()
    private let rim = SCNNode()
    private let ambient = SCNNode()
    private var lastLook: SkyLook?

    /// True for the copy that draws the widgets' pictures: no fades and no blinking, so every picture is the face itself.
    private let still: Bool

    /// `still` makes a separate scene for pictures, which never touches the one on screen.
    init(still: Bool = false) {
        self.still = still
        buildCamera()
        buildBody()
        buildFloor()
        buildLights()
        spin.addChildNode(body)
        spin.eulerAngles.y = Self.restAngle
        sway.addChildNode(spin)
        scene.rootNode.addChildNode(sway)
        buildScreenArt()
        setMood(.open)
        if !still { startLiving() }
    }

    // MARK: - Camera

    private func buildCamera() {
        let cam = SCNCamera()
        cam.projectionDirection = .vertical
        cam.zNear = 5
        cam.zFar = 900
        camera.camera = cam
        scene.rootNode.addChildNode(camera)
        frame(Framing(screenHeight: 874, centre: (226.7, 377.4), pointsPerCentimetre: 24.85), animated: false)
    }

    /// The mockup's camera: 144 cm away, 8 degrees up, aimed at the middle of NOCTIS (4.5 cm up, on the turning axis).
    /// `centre` is where that middle lands, in points of the view NOCTIS is drawn in, and `pointsPerCentimetre` how big it
    /// is there. On the mockup's 402 by 874 page that is (226.7, 377.4) and 24.85 points.
    struct Framing: Equatable {
        var screenHeight: Double
        var centre: (x: Double, y: Double)
        var pointsPerCentimetre: Double
        var width: Double = 402

        static func == (a: Framing, b: Framing) -> Bool {
            abs(a.screenHeight - b.screenHeight) < 0.5 && abs(a.centre.x - b.centre.x) < 0.5 && abs(a.centre.y - b.centre.y) < 0.5
                && abs(a.pointsPerCentimetre - b.pointsPerCentimetre) < 0.05 && abs(a.width - b.width) < 0.5
        }
    }

    /// Where NOCTIS's middle is on the screen and how big it is drawn there.
    struct Spot { var centre: CGPoint; var pointsPerCentimetre: Double }
    /// Tonight's NOCTIS, kept up to date by its page, so the night screen can start the trip from the same spot.
    var homeSpot: Spot?

    static let cameraDistance: Float = 144
    static let cameraPitch: Float = 8 * .pi / 180
    static let middle = SCNVector3(0, 4.60, 0)

    private var framing: Framing?

    func frame(_ f: Framing, animated: Bool = true, over seconds: TimeInterval = 0.45) {
        guard f.screenHeight > 100, f.pointsPerCentimetre > 1, f != framing else { return }
        framing = f
        let aim = Self.aim(f)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? seconds : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        camera.camera?.fieldOfView = aim.fov
        camera.eulerAngles = aim.angles
        camera.position = aim.position
        SCNTransaction.commit()
    }

    /// The camera for framing `f`: its field of view (the view's height holds `screenHeight / pointsPerCentimetre` cm at
    /// NOCTIS's distance), its tilt, and where it stands: slid, not turned, so NOCTIS's middle lands on `centre`.
    static func aim(_ f: Framing) -> (fov: CGFloat, angles: SCNVector3, position: SCNVector3) {
        let d = cameraDistance, pitch = cameraPitch
        let visible = Float(f.screenHeight / f.pointsPerCentimetre)
        let up = Float((f.screenHeight / 2 - f.centre.y) / f.pointsPerCentimetre)
        let right = Float((f.width / 2 - f.centre.x) / f.pointsPerCentimetre)
        let t = middle
        return (CGFloat(2 * atan(visible / 2 / d) * 180 / .pi), SCNVector3(-pitch, 0, 0),
                SCNVector3(t.x + right, t.y + d * sin(pitch) - up * cos(pitch), t.z + d * cos(pitch) + up * sin(pitch)))
    }

    /// Where a point of the scene lands in the view, in points, for framing `f`: the same pinhole sum the camera does. The
    /// page uses it to tell the sky where the sill's far edge and front edge are, so rain stops on the stone.
    static func project(_ p: SCNVector3, _ f: Framing) -> (x: Double, y: Double) {
        let d = Double(cameraDistance), pitch = Double(cameraPitch), k = f.pointsPerCentimetre
        let up = (f.screenHeight / 2 - f.centre.y) / k
        let right = (f.width / 2 - f.centre.x) / k
        let t = (x: Double(middle.x), y: Double(middle.y), z: Double(middle.z))
        let c = (x: t.x + right, y: t.y + d * sin(pitch) - up * cos(pitch), z: t.z + d * cos(pitch) + up * sin(pitch))
        let v = (x: Double(p.x) - c.x, y: Double(p.y) - c.y, z: Double(p.z) - c.z)
        // The camera looks along (0, -sin, -cos); its up is (0, cos, -sin).
        let depth = -v.y * sin(pitch) - v.z * cos(pitch)
        let height = v.y * cos(pitch) - v.z * sin(pitch)
        guard depth > 0.1 else { return (f.width / 2, f.screenHeight / 2) }
        let scale = d * k / depth
        return (f.width / 2 + v.x * scale, f.screenHeight / 2 - height * scale)
    }

    /// The sill's far edge and front edge on screen, in points.
    static func sillEdges(_ f: Framing) -> (top: Double, front: Double) {
        (project(SCNVector3(0, 0, -9), f).y, project(SCNVector3(0, 0, 10), f).y)
    }

    /// A camera for one widget picture: the page's own camera for a window onto the page (see `WidgetArt.Layout.window`),
    /// so NOCTIS, its sill and its shadow come out exactly as on the first screen, only smaller.
    func pictureCamera(_ f: Framing) -> SCNNode {
        pictureEye?.removeFromParentNode()
        let aim = Self.aim(f)
        let cam = SCNCamera()
        cam.fieldOfView = aim.fov
        cam.projectionDirection = .vertical
        cam.zNear = 5
        cam.zFar = 900
        let node = SCNNode()
        node.camera = cam
        node.eulerAngles = aim.angles
        node.position = aim.position
        scene.rootNode.addChildNode(node)
        pictureEye = node
        return node
    }

    /// The framing of a widget's window onto the page: the page's NOCTIS middle (226.7, 377.4) and 24.85 points to the
    /// centimetre, moved and shrunk as the window is.
    static func widgetFraming(_ layout: WidgetArt.Layout) -> Framing {
        let size = layout.size, k = layout.window.scale
        let c = layout.onWidget(226.7, 377.4)
        return Framing(screenHeight: size.height, centre: (c.x, c.y), pointsPerCentimetre: 24.85 * k, width: size.width)
    }

    private var pictureEye: SCNNode?

    // MARK: - The device

    private func buildBody() {
        // The case is the print files themselves: front shell and back shell, put together as they fit, smoothed where
        // the printer would round them and shaded in the hollows (made by design/model-from-print).
        let shell = SCNNode(geometry: Self.printedCase)
        shell.castsShadow = true
        body.addChildNode(shell)

        // The screen sits just behind the front lip, leaning back with the face (10 degrees).
        front.position = SCNVector3(0, Self.windowY, Self.windowZ)
        front.eulerAngles.x = -Float.pi / 18
        body.addChildNode(front)

        let screen = SCNPlane(width: Self.SW + 0.1, height: Self.SH + 0.1)
        screen.cornerRadius = 0.12
        screen.materials = [Self.glass()]
        front.addChildNode(SCNNode(geometry: screen))

        // The eyes sit just in front of the glass.
        eyes.position = SCNVector3(0, Self.eyeY, Self.eyeZ)
        front.addChildNode(eyes)

        // The USB-C socket inside the round hole at the back.
        let socket = SCNNode(geometry: SCNCylinder(radius: 0.62, height: 0.05))
        socket.geometry?.materials = [Self.matte(0x0B0B0C, roughness: 0.6)]
        socket.eulerAngles.x = .pi / 2
        socket.position = SCNVector3(3.1, 0.82, -4.92)
        body.addChildNode(socket)
        let port = SCNNode(geometry: SCNBox(width: 0.9, height: 0.32, length: 0.06, chamferRadius: 0.15))
        port.geometry?.materials = [Self.matte(0x6E6E72, roughness: 0.35)]
        port.position = SCNVector3(3.1, 0.82, -4.88)
        body.addChildNode(port)

        // Spin round the middle of the device's footprint.
        body.position = SCNVector3(0, 0, 0.92)
    }

    /// The middle of the screen window, in the case's own centimetres (base on y = 0, face forward).
    static let windowY: Float = 4.734, windowZ: Float = 2.365
    static let eyeY = Float(0.015 * SH)
    static let eyeZ: Float = 0.012

    /// The case's mesh from `Resources/Model/noctis-body.bin`: "NCM1", vertex count, index count and index size (UInt32
    /// each), then positions (3 Float32, cm), then per vertex 3 Int8 normal components and a UInt8 of how open that
    /// spot is to the room (0 inside a vent, 255 on a flat face), then the triangle indices.
    static let printedCase: SCNGeometry = {
        guard let url = Bundle.main.url(forResource: "noctis-body", withExtension: "bin"),
              let data = try? Data(contentsOf: url), let geometry = caseGeometry(data) else {
            // Never expected: the file ships in the app. A plain block keeps the page whole.
            let box = SCNBox(width: W, height: H, length: FD + RD, chamferRadius: 0.4)
            box.materials = [plastic(repeat: 2.25)]
            return box
        }
        return geometry
    }()

    static func caseGeometry(_ data: Data) -> SCNGeometry? {
        guard data.count > 16, data.prefix(4) == Data("NCM1".utf8) else { return nil }
        func u32(_ at: Int) -> Int { Int(data.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: at, as: UInt32.self) }) }
        let nv = u32(4), ni = u32(8), isz = u32(12)
        let pBytes = nv * 12, nBytes = nv * 4
        guard isz == 2 || isz == 4, data.count == 16 + pBytes + nBytes + ni * isz else { return nil }
        let positions = data.subdata(in: 16..<16 + pBytes)
        var normals = [SIMD3<Float>](), uvs = [SIMD2<Float>](), shade = [SIMD3<Float>]()
        normals.reserveCapacity(nv); uvs.reserveCapacity(nv); shade.reserveCapacity(nv)
        data.withUnsafeBytes { raw in
            for i in 0..<nv {
                let p = SIMD3<Float>(raw.loadUnaligned(fromByteOffset: 16 + i * 12, as: Float.self),
                                     raw.loadUnaligned(fromByteOffset: 20 + i * 12, as: Float.self),
                                     raw.loadUnaligned(fromByteOffset: 24 + i * 12, as: Float.self))
                let o = 16 + pBytes + i * 4
                let n = simd_normalize(SIMD3<Float>(Float(raw.load(fromByteOffset: o, as: Int8.self)),
                                                    Float(raw.load(fromByteOffset: o + 1, as: Int8.self)),
                                                    Float(raw.load(fromByteOffset: o + 2, as: Int8.self))) + 1e-6)
                normals.append(n)
                // Box mapping for the marble flecks: each face takes the two axes it lies along, one tile per 4 cm.
                let a = simd_abs(n)
                let uv = a.x >= a.y && a.x >= a.z ? SIMD2(p.z, p.y) : (a.y >= a.z ? SIMD2(p.x, p.z) : SIMD2(p.x, p.y))
                uvs.append(uv / 4)
                // Hollows darker: vents and the inside of holes read as depth, not as flat white.
                let open = Float(raw.load(fromByteOffset: o + 3, as: UInt8.self)) / 255
                let v = 0.1 + 0.9 * open
                shade.append(SIMD3(v, v, v))
            }
        }
        let indices = data.subdata(in: 16 + pBytes + nBytes..<data.count)
        let sources = [
            SCNGeometrySource(data: positions, semantic: .vertex, vectorCount: nv, usesFloatComponents: true,
                              componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0, dataStride: 12),
            SCNGeometrySource(data: normals.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .normal, vectorCount: nv,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0,
                              dataStride: MemoryLayout<SIMD3<Float>>.stride),
            SCNGeometrySource(data: uvs.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .texcoord, vectorCount: nv,
                              usesFloatComponents: true, componentsPerVector: 2, bytesPerComponent: 4, dataOffset: 0,
                              dataStride: MemoryLayout<SIMD2<Float>>.stride),
            SCNGeometrySource(data: shade.withUnsafeBufferPointer { Data(buffer: $0) }, semantic: .color, vectorCount: nv,
                              usesFloatComponents: true, componentsPerVector: 3, bytesPerComponent: 4, dataOffset: 0,
                              dataStride: MemoryLayout<SIMD3<Float>>.stride),
        ]
        let element = SCNGeometryElement(data: indices, primitiveType: .triangles, primitiveCount: ni / 3, bytesPerIndex: isz)
        let geometry = SCNGeometry(sources: sources, elements: [element])
        geometry.materials = [plastic(repeat: 1)]
        return geometry
    }

    // MARK: - The eyes

    private var frozen = false
    /// The page's mood; a poke or a quirk can show another for a moment, then this one comes back.
    private var pageMood: StageMood = .open
    private var pageFreeze = false
    private var override: StageMood?

    func setMood(_ next: StageMood, freeze: Bool = false) {
        pageMood = next
        pageFreeze = freeze
        applyMood(override ?? next, freeze: freeze)
    }

    /// Shows `mood` instead of the page's for now; nil gives the page's back.
    private func overrideMood(_ mood: StageMood?) {
        override = mood
        applyMood(mood ?? pageMood, freeze: pageFreeze)
    }

    private func applyMood(_ next: StageMood, freeze: Bool) {
        guard next != mood || frozen != freeze else { return }
        let old = frozen == freeze ? mood : nil
        frozen = freeze
        let still = self.still || freeze
        mood = next
        var dx: Float = 0, dy: Float = 0
        if case let .look(x, y) = next { dx = Float(x) * 0.5; dy = Float(y) * 0.38 }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = still ? 0 : 0.35
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        eyes.position.x = dx
        eyes.position.z = Self.eyeZ
        SCNTransaction.commit()

        // Looking somewhere else is the same eyes moving; any other change draws the new shape and crossfades to it.
        if let old, Self.shapeKey(old) == Self.shapeKey(next) {
            face?.position.y = dy
            return
        }
        let newFace = Self.face(for: next)
        newFace.position.y = dy
        if still {
            face?.removeFromParentNode()
            eyes.addChildNode(newFace)
            face = newFace
            return
        }
        newFace.opacity = 0
        eyes.addChildNode(newFace)
        newFace.runAction(.fadeIn(duration: 0.22))
        if let face {
            face.removeAllActions()
            face.runAction(.sequence([.fadeOut(duration: 0.18), .removeFromParentNode()]))
        }
        face = newFace
        if Self.blinks(next) { startBlinking(newFace) }
    }

    private static func shapeKey(_ mood: StageMood) -> String {
        switch mood {
        case .open, .look: return "open"
        case .happy: return "happy"
        case .sleepy: return "sleepy"
        case .closed: return "closed"
        case .surprised: return "surprised"
        case .sad: return "sad"
        case .cross(let k): return "cross\(Int((k * 4).rounded()))"
        }
    }

    private static func blinks(_ mood: StageMood) -> Bool {
        switch mood {
        case .open, .look, .surprised, .sad, .cross: return true
        default: return false
        }
    }

    private func startBlinking(_ node: SCNNode) {
        let blink = SCNAction.sequence([
            .wait(duration: 3.6, withRange: 3.4),
            Self.scaleY(from: 1, to: 0.08, duration: 0.07),
            Self.scaleY(from: 0.08, to: 1, duration: 0.11),
        ])
        node.runAction(.repeatForever(blink), forKey: "blink")
    }

    static func face(for mood: StageMood) -> SCNNode {
        let ew = 0.13 * SW, eh = ew * 1.25, gap = 0.08 * SW
        let node = SCNNode()
        let white = constant(0xF7F7F5)
        func pill(_ w: CGFloat, _ h: CGFloat) -> UIBezierPath {
            UIBezierPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: min(w, h) / 2)
        }
        func oval(_ w: CGFloat, _ h: CGFloat) -> UIBezierPath {
            UIBezierPath(ovalIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
        for side: CGFloat in [-1, 1] {
            let cx = side * (gap / 2 + ew / 2)
            var y: CGFloat = 0
            let path: UIBezierPath
            switch mood {
            case .open, .look:
                path = pill(ew, eh)
            case .surprised:
                path = oval(ew * 1.06, eh * 1.16)
            case .sad:
                path = oval(ew, eh * 0.68)
                y = -eh * 0.2
            case .sleepy:
                path = oval(ew * 1.04, eh * 0.5)
                y = -eh * 0.18
            case .closed:
                path = pill(ew * 1.18, ew * 0.17)
                y = -eh * 0.1
            case .cross(let k):
                // A round-bottomed eye whose top is cut on a slant, low at the inner corner: a frown without a brow.
                let h = eh * CGFloat(0.8 - 0.18 * k), r = ew / 2
                let slant = ew * CGFloat(0.22 + 0.5 * k)
                let outer = side * ew / 2, inner = -side * ew / 2
                let p = UIBezierPath()
                p.move(to: CGPoint(x: outer, y: h / 2))
                p.addLine(to: CGPoint(x: outer, y: -h / 2 + r))
                for i in 1...24 {
                    // Round the bottom, from the outer side to the inner one.
                    let a = CGFloat.pi + CGFloat(i) / 24 * CGFloat.pi
                    let x = side < 0 ? r * cos(a) : -r * cos(a)
                    p.addLine(to: CGPoint(x: x, y: -h / 2 + r + r * sin(a)))
                }
                p.addLine(to: CGPoint(x: inner, y: h / 2 - slant))
                p.close()
                path = p
                y = -eh * 0.06
            case .happy:
                // An upside-down U: the arc of a ring, its ends rounded.
                let arc = UIBezierPath(arcCenter: .zero, radius: ew * 0.55, startAngle: .pi * 0.1, endAngle: .pi * 0.9, clockwise: true)
                let ring = arc.cgPath.copy(strokingWithWidth: ew * 0.26, lineCap: .round, lineJoin: .round, miterLimit: 1)
                path = UIBezierPath(cgPath: ring)
                y = -eh * 0.15
            }
            path.flatness = 0.004
            let shape = SCNShape(path: path, extrusionDepth: 0)
            shape.materials = [white]
            let eye = SCNNode(geometry: shape)
            eye.position = SCNVector3(Float(cx), Float(y), 0.016)
            eye.castsShadow = false
            node.addChildNode(eye)
        }
        return node
    }

    // MARK: - Touch

    private var dragBase: Float?

    /// A finger turns NOCTIS like something on a turntable, all the way round if it likes.
    func drag(by points: CGFloat) {
        if dragBase == nil {
            spin.removeAction(forKey: "settle")
            contactTurn.removeAction(forKey: "settle")
            dragBase = spin.presentation.eulerAngles.y - Float(points / 150)
        }
        turn(to: (dragBase ?? Self.restAngle) + Float(points / 150))
    }

    private func turn(to angle: Float) {
        spin.eulerAngles.y = angle
        contactTurn.eulerAngles.y = angle
    }

    /// The finger lifted: NOCTIS keeps turning with the speed it was given, slows, and after a moment comes back round.
    func endDrag(velocity: CGFloat = 0) {
        dragBase = nil
        let coast = max(min(velocity / 150 * 0.42, 5), -5)
        let away = SCNAction.rotateBy(x: 0, y: coast, z: 0, duration: 1.3)
        away.timingFunction = { t in 1 - pow(1 - t, 3) }
        let home = SCNAction.rotateTo(x: 0, y: CGFloat(Self.restAngle), z: 0, duration: 1.8, usesShortestUnitArc: true)
        home.timingMode = .easeInEaseOut
        let settle = SCNAction.sequence([away, .wait(duration: 1.1), home])
        spin.runAction(settle, forKey: "settle")
        contactTurn.runAction(settle, forKey: "settle")
    }

    /// The lamp swells once and settles: NOCTIS has heard you.
    func pulse() {
        guard !still, !dark, let light = key.light else { return }
        let base = keyLevel
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.16
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
        light.intensity = base * 1.55
        SCNTransaction.commit()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.16) { [weak self] in
            guard let self, !self.dark else { return }
            SCNTransaction.begin()
            SCNTransaction.animationDuration = 0.95
            SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeOut)
            light.intensity = self.keyLevel
            SCNTransaction.commit()
        }
    }

    /// A tap on NOCTIS: it blinks, and the light answers.
    func poke() {
        if let face, Self.blinks(mood ?? .open), !frozen {
            face.runAction(.sequence([Self.scaleY(from: 1, to: 0.06, duration: 0.07), Self.scaleY(from: 0.06, to: 1, duration: 0.14)]))
        }
        pulse()
    }

    /// Squeezes a node to `to` of its height (SceneKit's own scale action is the same on every axis).
    private static func scaleY(from: Float, to: Float, duration: TimeInterval) -> SCNAction {
        SCNAction.customAction(duration: duration) { node, elapsed in
            let t = duration > 0 ? Float(elapsed) / Float(duration) : 1
            node.scale.y = from + (to - from) * min(max(t, 0), 1)
        }
    }

    // MARK: - Alive

    private var quirkToken = 0

    /// Left alone, NOCTIS now and then glances to one side and back. Tilting the phone looks a little way round it.
    private func startLiving() {
        let glance = SCNAction.sequence([.wait(duration: 14, withRange: 10), .run { [weak self] _ in
            DispatchQueue.main.async { self?.glance() }
        }])
        clock.runAction(.repeatForever(glance))
        scene.rootNode.addChildNode(clock)
        sway.runAction(.repeatForever(.customAction(duration: 60) { node, _ in
            let v = MotionSource.shared.vector
            node.eulerAngles.y += (Float(v.x) * 0.16 - node.eulerAngles.y) * 0.12
            node.eulerAngles.x += (Float(v.y) * 0.05 - node.eulerAngles.x) * 0.12
        }))
    }

    private let clock = SCNNode()

    private func glance() {
        guard override == nil, !frozen, !dark, pageMood == .open else { return }
        quirkToken += 1
        let token = quirkToken
        overrideMood(.look(x: Bool.random() ? 0.6 : -0.6, y: 0.1))
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
            guard let self, self.quirkToken == token else { return }
            self.overrideMood(nil)
        }
    }

    // MARK: - The alarm, on its screen

    private let screenArt = SCNNode()

    private func buildScreenArt() {
        let plane = SCNPlane(width: Self.SW, height: Self.SH)
        plane.cornerRadius = 0.12
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.writesToDepthBuffer = true
        plane.materials = [m]
        screenArt.geometry = plane
        screenArt.position = SCNVector3(0, 0, 0.05)
        screenArt.opacity = 0
        screenArt.castsShadow = false
        front.addChildNode(screenArt)
    }

    /// How many views are drawing the shared scene right now.
    private(set) var viewsShowing = 0
    /// The views drawing the scene, to tell whether one is really on screen (a page pushed over it, or another tab,
    /// takes it out of the window while it stays attached).
    private let views = NSHashTable<SCNView>.weakObjects()

    func viewAttached(_ on: Bool, view: SCNView? = nil) {
        viewsShowing = max(0, viewsShowing + (on ? 1 : -1))
        if let view { on ? views.add(view) : views.remove(view) }
        if !still, viewsShowing > 0 != tilting {
            tilting.toggle()
            tilting ? MotionSource.shared.acquire() : MotionSource.shared.release()
        }
    }

    /// True when a view on screen is drawing NOCTIS now, so the alarm moment will be seen.
    var canBeSeen: Bool {
        views.allObjects.contains { view in
            view.scene === scene && view.window != nil && !view.isHidden && view.alpha > 0.01 && view.bounds.width > 0
        }
    }

    private var tilting = false
    private var alarmToken = 0

    /// An alarm was just set: the eyes close, the time appears on NOCTIS's screen, a tick is drawn under it with a buzz,
    /// the light swells, and the eyes come back. Timed on the main queue and faded with transactions, not scene actions,
    /// so it plays the same every time and can never leave the eyes hidden.
    func showAlarmSet(time: String, suffix: String?, hold: Bool = false) {
        let frames = (0...14).map { NoctisScreenArt.alarmSet(time: time, suffix: suffix, tick: CGFloat($0) / 14) }
        quirkToken += 1
        alarmToken += 1
        let token = alarmToken
        screenArt.removeAllActions()
        eyes.removeAllActions()
        let art = screenArt.geometry?.firstMaterial
        art?.diffuse.contents = frames[0]
        if still || hold {
            art?.diffuse.contents = frames[14]
            screenArt.opacity = 1
            screenArt.scale = SCNVector3(1, 1, 1)
            eyes.opacity = 0
            return
        }
        func at(_ seconds: Double, _ block: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) { [weak self] in
                guard let self, self.alarmToken == token else { return }
                block()
            }
        }
        screenArt.opacity = 0
        screenArt.scale = SCNVector3(0.9, 0.9, 1)
        Self.animate(0.14, .easeIn) { self.eyes.scale = SCNVector3(1, 0.08, 1) }
        at(0.14) { Self.animate(0.06) { self.eyes.opacity = 0 } }
        at(0.22) {
            self.eyes.scale = SCNVector3(1, 1, 1)
            Self.animate(0.32, .easeOut) {
                self.screenArt.opacity = 1
                self.screenArt.scale = SCNVector3(1, 1, 1)
            }
        }
        for i in 1...14 { at(0.62 + 0.03 * Double(i)) { art?.diffuse.contents = frames[i] } }
        at(1.08) {
            Haptics.success()
            self.pulse()
        }
        at(3.1) { Self.animate(0.3) { self.screenArt.opacity = 0 } }
        at(3.4) { Self.animate(0.25) { self.eyes.opacity = 1 } }
        at(4.7) { self.overrideMood(nil) }
    }

    /// The face back as it should be: no alarm on the screen, eyes open.
    private func clearScreen() {
        alarmToken += 1
        screenArt.removeAllActions()
        eyes.removeAllActions()
        screenArt.opacity = 0
        eyes.opacity = 1
        eyes.scale = SCNVector3(1, 1, 1)
    }

    private static func animate(_ duration: TimeInterval, _ timing: CAMediaTimingFunctionName = .easeInEaseOut,
                                _ changes: () -> Void) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: timing)
        changes()
        SCNTransaction.commit()
    }

    // MARK: - Lights down, lights up

    /// True from Start sleep until the morning.
    private(set) var dark = false
    /// How far the studio's lights are up, 0 to 1. At 0 only a thread of light runs along NOCTIS's edge.
    private var house: Double = 1
    private var keyLevel: CGFloat = 0

    /// Start sleep: the lamp goes down over `seconds`, the eyes close, and a thin edge of light is left, breathing slowly.
    func goDark(over seconds: TimeInterval = 2.4) {
        guard !dark else { return }
        dark = true
        house = 0
        quirkToken += 1
        clearScreen()
        overrideMood(.closed)
        if let lastLook { apply(lastLook, duration: seconds) }
        Self.animate(seconds) { self.eyes.opacity = 0.32 }
        guard !still else { return }
        let breath = CABasicAnimation(keyPath: "intensity")
        breath.fromValue = Self.edge
        breath.toValue = Self.edge * 0.38
        breath.duration = 3.6
        breath.autoreverses = true
        breath.repeatCount = .infinity
        breath.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        breath.beginTime = CACurrentMediaTime() + seconds
        rim.light?.addAnimation(breath, forKey: "breath")
    }

    /// The morning: the light comes back up over `seconds` and the eyes open partway through.
    func comeBack(over seconds: TimeInterval = 0.8) {
        guard dark else { return }
        dark = false
        house = 1
        quirkToken += 1
        let token = quirkToken
        rim.light?.removeAnimation(forKey: "breath", blendOutDuration: 0.6)
        if let lastLook { apply(lastLook, duration: seconds) }
        Self.animate(seconds * 0.6) { self.eyes.opacity = 1 }
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds * 0.55) { [weak self] in
            guard let self, self.quirkToken == token else { return }
            self.overrideMood(nil)
        }
    }

    /// The edge light at night.
    private static let edge: CGFloat = 420

    /// The floor and the footprint on it.
    private let ledge = SCNNode()

    // MARK: - The floor

    /// Lights that reach the floor: only the lamp, so everything past its pool stays black.
    private static let onFloor = 4

    private func buildFloor() {
        let floor = SCNFloor()
        floor.reflectivity = 0.2
        floor.reflectionFalloffEnd = 9
        floor.reflectionResolutionScaleFactor = 0.6
        floor.reflectionCategoryBitMask = 1
        let m = SCNMaterial()
        m.lightingModel = .lambert
        m.diffuse.contents = UIColor(white: 0.13, alpha: 1)
        m.specular.contents = UIColor.black
        floor.materials = [m]
        let node = SCNNode(geometry: floor)
        node.categoryBitMask = Self.onFloor
        node.castsShadow = false
        scene.rootNode.addChildNode(ledge)
        ledge.addChildNode(node)

        // A faint darkening right where NOCTIS touches the floor, which turns with it.
        let plane = SCNPlane(width: 15.5, height: 15.5)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.transparent.contents = Self.contactImage
        m.transparencyMode = .aOne
        m.writesToDepthBuffer = false
        plane.materials = [m]
        contact.geometry = plane
        contact.eulerAngles.x = -.pi / 2
        contact.castsShadow = false
        contact.renderingOrder = 5
        contact.categoryBitMask = 2
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.02, 0.3)
        holder.addChildNode(contact)
        contactTurn.addChildNode(holder)
        contactTurn.eulerAngles.y = Self.restAngle
        ledge.addChildNode(contactTurn)
    }

    private let contact = SCNNode()
    private let contactTurn = SCNNode()

    /// The footprint's soft edge: a rounded square, blurred.
    private static let contactImage: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: imageFormat).image { ctx in
            let c = ctx.cgContext
            let side: CGFloat = 256 * 8.6 / 15.5
            let rect = CGRect(x: 128 - side / 2, y: 128 - side / 2, width: side, height: side)
            // Drawn off the canvas with its shadow falling on it: only the blurred shadow is left.
            c.setShadow(offset: CGSize(width: 0, height: 600), blur: 26, color: UIColor(white: 0, alpha: 0.9).cgColor)
            c.setFillColor(UIColor.black.cgColor)
            c.addPath(UIBezierPath(roundedRect: rect.offsetBy(dx: 0, dy: -600), cornerRadius: 26).cgPath)
            c.fillPath()
        }
    }()

    // MARK: - The light

    private func buildLights() {
        // One lamp in a dark studio: a soft-edged cone, so the floor falls away to black around NOCTIS.
        let keyLight = SCNLight()
        keyLight.type = .spot
        keyLight.spotInnerAngle = 4
        keyLight.spotOuterAngle = 24
        keyLight.castsShadow = true
        keyLight.shadowMode = .forward
        keyLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        keyLight.shadowSampleCount = 24
        keyLight.shadowRadius = 4
        keyLight.shadowBias = 1.5
        keyLight.shadowColor = UIColor(white: 0, alpha: 1)
        keyLight.zNear = 1
        keyLight.zFar = 260
        key.light = keyLight
        scene.rootNode.addChildNode(key)

        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.categoryBitMask = 1
        fill.light = fillLight
        fill.position = SCNVector3(18, 6, 20)
        fill.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(fill)

        let rimLight = SCNLight()
        rimLight.type = .directional
        rimLight.categoryBitMask = 1
        rim.light = rimLight
        rim.position = SCNVector3(18, 12, -14)
        rim.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(rim)

        // The mockup has no flat ambient light: the shadow side is lit by the room's reflections alone.
        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambientLight.intensity = 0
        ambient.light = ambientLight
        scene.rootNode.addChildNode(ambient)

        scene.lightingEnvironment.contents = Self.roomImage
        scene.lightingEnvironment.intensity = 0.3
    }

    /// The mockup's lights are in its render page's units; SceneKit's are lumens. 1 there is about 318 here before the
    /// render page's filmic tone curve, which softens bright light: strong lights are scaled down a little more.
    private static func lumens(_ v: Double) -> CGFloat {
        CGFloat(v * 318 * 0.78 / (1 + max(0, v - 2.5) * 0.06))
    }

    /// Lights NOCTIS for the hour, moving there over `duration` seconds so the change is never seen as a jump.
    func apply(_ look: SkyLook, duration: TimeInterval) {
        let d = look.lightDirection
        let l = look.stage
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .linear)

        // The lamp follows the sun or the moon round NOCTIS, but never so low or so far behind that the shape is lost.
        let x = max(min(d.x, 0.86), -0.86), y = max(min(d.y, 0.86), 0.42), z = max(d.z, 0.24)
        let far = 90 / (x * x + y * y + z * z).squareRoot()
        key.position = SCNVector3(Float(x * far), Float(y * far), Float(z * far))
        key.look(at: SCNVector3(0, 3, 0))
        key.light?.color = l.key.mixed(with: SkyColor(0xFFFFFF), 0.3).uiColor
        keyLevel = Self.lumens(l.keyIntensity).clamped(420, 900) * CGFloat(house)
        key.light?.intensity = keyLevel
        key.light?.shadowRadius = CGFloat(3 + l.spread * 0.6)
        fill.light?.color = l.fill.uiColor
        fill.light?.intensity = 26 * CGFloat(house)
        rim.light?.color = l.rim.mixed(with: SkyColor(0xFFFFFF), 0.4).uiColor
        rim.light?.intensity = Self.edge + 380 * CGFloat(house)
        contact.opacity = 0.5
        SCNTransaction.commit()
        scene.lightingEnvironment.intensity = CGFloat(0.02 + 0.12 * house)
        lastLook = look
    }

    // MARK: - Materials and pictures

    private static func matte(_ hex: UInt32, roughness: Double) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(Color(hex: hex))
        m.roughness.contents = roughness
        m.metalness.contents = 0.0
        return m
    }

    private static func constant(_ hex: UInt32) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor(Color(hex: hex))
        return m
    }

    /// The speckled plastic of the case: light cool grey with darker grey chips, a 4 cm tile.
    private static func plastic(repeat count: Float) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = speckleImage
        m.diffuse.wrapS = .repeat
        m.diffuse.wrapT = .repeat
        m.diffuse.contentsTransform = SCNMatrix4MakeScale(count, count, 1)
        // The mockup's printed marble plastic: matte, with the flecks raised a touch so they catch the light.
        m.roughness.contents = 0.78
        m.metalness.contents = 0.0
        m.normal.contents = speckleBump
        m.normal.wrapS = .repeat
        m.normal.wrapT = .repeat
        m.normal.contentsTransform = SCNMatrix4MakeScale(count, count, 1)
        m.normal.intensity = 0.25
        return m
    }

    /// The screen's glass: black when the screen is dark, with a soft sheen where the light catches it.
    static func glass() -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = UIColor(white: 0.004, alpha: 1)
        m.roughness.contents = 0.22
        m.metalness.contents = 0.0
        m.clearCoat.contents = 0.6
        m.clearCoatRoughness.contents = 0.08
        return m
    }

    private static let speckleImage: UIImage = {
        let n = 1024
        return UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: imageFormat).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor(red: 0.886, green: 0.886, blue: 0.875, alpha: 1).cgColor)
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            var seed: UInt64 = 11
            func rnd() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(Double(seed >> 11) / Double(1 << 53))
            }
            func shard(_ cx: CGFloat, _ cy: CGFloat, _ r: CGFloat) {
                let k = 5 + Int(rnd() * 4), rot = rnd() * 6.28, st = 0.45 + rnd() * 0.5
                c.beginPath()
                for i in 0..<k {
                    let a = rot + CGFloat(i) / CGFloat(k) * 6.283
                    let rr = r * (0.55 + rnd() * 0.6) * (i % 2 == 1 ? st : 1)
                    let p = CGPoint(x: cx + cos(a) * rr, y: cy + sin(a) * rr * (0.5 + st * 0.5))
                    if i == 0 { c.move(to: p) } else { c.addLine(to: p) }
                }
                c.closePath()
                let g = (80 + rnd() * 50) / 255
                c.setFillColor(UIColor(red: g, green: g, blue: g + 0.012, alpha: 1).cgColor)
                c.fillPath()
            }
            for _ in 0..<1400 { shard(rnd() * CGFloat(n), rnd() * CGFloat(n), 1.2 + rnd() * 2.2) }
            for _ in 0..<800 { shard(rnd() * CGFloat(n), rnd() * CGFloat(n), 3 + pow(rnd(), 2) * 8) }
            for _ in 0..<40 { shard(rnd() * CGFloat(n), rnd() * CGFloat(n), 8 + rnd() * 6) }
        }
    }()

    /// The room round NOCTIS, for the glass and the plastic to reflect: the mockup was lit by three.js's neutral studio
    /// room (grey walls, a few soft light panels), so this is a small panorama of the same.
    static let roomImage: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 512, height: 256), format: imageFormat).image { ctx in
            let c = ctx.cgContext
            let walls = [UIColor(white: 0.42, alpha: 1).cgColor, UIColor(white: 0.55, alpha: 1).cgColor,
                         UIColor(white: 0.5, alpha: 1).cgColor, UIColor(white: 0.28, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: walls as CFArray, locations: [0, 0.4, 0.52, 1])!
            c.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 256), options: [])
            // Soft panels: one big one high on the left, two narrow ones front right and behind.
            c.setShadow(offset: .zero, blur: 14, color: UIColor.white.cgColor)
            c.setFillColor(UIColor(white: 1, alpha: 1).cgColor)
            for r in [CGRect(x: 60, y: 30, width: 120, height: 46), CGRect(x: 330, y: 60, width: 40, height: 70),
                      CGRect(x: 440, y: 40, width: 50, height: 40), CGRect(x: 230, y: 8, width: 70, height: 22)] {
                c.fill(r)
            }
        }
    }()

    /// The case's flecks as a normal map, so they catch the light like the mockup's bump: worked out from the speckle's own
    /// light and dark, flecks sitting a hair lower than the plastic round them.
    private static let speckleBump: UIImage? = {
        guard let cg = speckleImage.cgImage else { return nil }
        let n = cg.width, m = cg.height
        var grey = [UInt8](repeating: 0, count: n * m)
        guard let gc = CGContext(data: &grey, width: n, height: m, bitsPerComponent: 8, bytesPerRow: n,
                                 space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return nil }
        gc.draw(cg, in: CGRect(x: 0, y: 0, width: n, height: m))
        var out = [UInt8](repeating: 255, count: n * m * 4)
        let strength = 2.2
        for y in 0..<m {
            for x in 0..<n {
                func h(_ i: Int, _ j: Int) -> Double { Double(grey[((j + m) % m) * n + (i + n) % n]) / 255 }
                let dx = (h(x + 1, y) - h(x - 1, y)) * strength
                let dy = (h(x, y + 1) - h(x, y - 1)) * strength
                let len = sqrt(dx * dx + dy * dy + 1)
                let k = (y * n + x) * 4
                out[k] = UInt8(max(0, min(255, (-dx / len * 0.5 + 0.5) * 255)))
                out[k + 1] = UInt8(max(0, min(255, (dy / len * 0.5 + 0.5) * 255)))
                out[k + 2] = UInt8(max(0, min(255, (1 / len * 0.5 + 0.5) * 255)))
            }
        }
        guard let provider = CGDataProvider(data: Data(out) as CFData),
              let image = CGImage(width: n, height: m, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: n * 4,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else { return nil }
        return UIImage(cgImage: image)
    }()

    private static let imageFormat: UIGraphicsImageRendererFormat = {
        let f = UIGraphicsImageRendererFormat()
        f.scale = 1
        f.opaque = false
        return f
    }()
}

/// The view the scene is drawn in, with a clear background so the sky shows round NOCTIS. Only the page on screen draws it.
struct NoctisStageView: UIViewRepresentable {
    let look: SkyLook
    /// How long the light takes to reach this look: the time until the next one arrives, so the light never stops moving.
    var duration: TimeInterval = 2
    let mood: StageMood
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Where NOCTIS stands in this view; nil keeps the last framing.
    var framing: NoctisScene.Framing?
    /// Seconds the camera takes to reach a new framing.
    var glide: TimeInterval = 0
    /// Off while the night screen is dimmed: the last picture stays and the phone rests.
    var playing = true

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.backgroundColor = .clear
        view.isOpaque = false
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = false
        view.preferredFramesPerSecond = 60
        view.isUserInteractionEnabled = false
        view.isAccessibilityElement = false
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let stage = NoctisScene.shared
        if active {
            if view.scene !== stage.scene {
                view.scene = stage.scene
                view.pointOfView = stage.camera
                stage.viewAttached(true, view: view)
            }
            view.isPlaying = playing && !Self.still && !reduceMotion
        } else {
            view.isPlaying = false
            if view.scene === stage.scene { view.scene = nil; stage.viewAttached(false, view: view) }
            return
        }
        if let framing { stage.frame(framing, animated: glide > 0 && !reduceMotion, over: glide) }
        stage.apply(look, duration: reduceMotion ? 0 : duration)
        stage.setMood(mood, freeze: reduceMotion)
    }

    /// The demo draws NOCTIS without its idle animations, so the screenshot tests find the app idle.
    private static var still: Bool {
        #if DEBUG
        return Demo.scenario != nil && !Demo.live
        #else
        return false
        #endif
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        if view.scene === NoctisScene.shared.scene { NoctisScene.shared.viewAttached(false, view: view) }
        view.scene = nil
    }
}

private extension CGFloat {
    func clamped(_ low: CGFloat, _ high: CGFloat) -> CGFloat { Swift.min(Swift.max(self, low), high) }
}
