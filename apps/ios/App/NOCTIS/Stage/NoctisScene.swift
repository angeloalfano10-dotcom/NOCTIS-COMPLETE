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

/// NOCTIS in 3D, standing on a stone sill: one scene shared by every page, so it keeps its pose from page to page. Lit by
/// the sky: the key light comes from where the sun or the moon is on the arc, so the shadow falls on the sill away from it.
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

    private let spin = SCNNode()
    private let body = SCNNode()
    private let front = SCNNode()
    private let eyes = SCNNode()
    private var face: SCNNode?
    private var mood: StageMood?

    // The sill and the light
    private let sillTopMaterial = SCNMaterial()
    private let sillFrontMaterial = SCNMaterial()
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
        buildSill()
        buildLights()
        spin.addChildNode(body)
        spin.eulerAngles.y = Self.restAngle
        scene.rootNode.addChildNode(spin)
        buildScreenArt()
        buildSteam()
        setMood(.open)
        if !still { startQuirks() }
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

    func frame(_ f: Framing, animated: Bool = true) {
        guard f.screenHeight > 100, f.pointsPerCentimetre > 1, f != framing else { return }
        framing = f
        let aim = Self.aim(f)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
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

    /// While a finger drags across the page: NOCTIS turns with it, and its eyes follow.
    func followPull(_ fraction: CGFloat) {
        SCNTransaction.begin()
        SCNTransaction.animationDuration = fraction == 0 ? 0.18 : 0
        eyes.position.y = Self.eyeY - Float(fraction) * 0.72
        SCNTransaction.commit()
    }

    func drag(by points: CGFloat) {
        let angle = Self.restAngle + Float(points / 160)
        spin.removeAction(forKey: "settle")
        spin.eulerAngles.y = max(min(angle, 1.1), -1.6)
        contactTurn.removeAction(forKey: "settle")
        contactTurn.eulerAngles.y = spin.eulerAngles.y
        eyes.position.x = Float(max(min(points / 260, 1), -1)) * 0.45
    }

    /// The finger lifted: NOCTIS turns back to its rest, slowly.
    func endDrag() {
        let settle = SCNAction.rotateTo(x: 0, y: CGFloat(Self.restAngle), z: 0, duration: 1.1, usesShortestUnitArc: true)
        settle.timingMode = .easeInEaseOut
        spin.runAction(.sequence([.wait(duration: 0.25), settle]), forKey: "settle")
        contactTurn.runAction(.sequence([.wait(duration: 0.25), settle]), forKey: "settle")
        var dx: Float = 0
        if case let .look(x, _) = mood { dx = Float(x) * 0.5 }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = 0.5
        eyes.position.x = dx
        SCNTransaction.commit()
    }

    /// A hop: up and back down on the sill.
    func hop() {
        // Tracks over the resting values, like the landing: a hop can never leave NOCTIS floating.
        guard !spin.animationKeys.contains("hop.move"), !launched else { return }
        spin.addAnimation(Self.track("position", duration: 0.37, samples: 24) { t in
            let s = t * 0.37
            let y = s < 0.17 ? 1.1 * Self.easeOut(s / 0.17) : 1.1 * (1 - Self.easeIn((s - 0.17) / 0.2))
            return NSValue(scnVector3: SCNVector3(0, Float(y), 0))
        }, forKey: "hop.move")
        spin.addAnimation(Self.track("scale", duration: 0.55, samples: 24) { t in
            let s = t * 0.55
            let y: Double
            switch s {
            case ..<0.37: y = 1
            case ..<0.43: y = 1 - 0.05 * ((s - 0.37) / 0.06)
            default: y = 0.95 + 0.05 * Self.easeOut((s - 0.43) / 0.12)
            }
            return NSValue(scnVector3: SCNVector3(1, Float(y), 1))
        }, forKey: "hop.scale")
        // The footprint fades as NOCTIS leaves the stone and comes back as it lands.
        let base = Double(contact.opacity)
        contact.addAnimation(Self.track("opacity", duration: 0.37, samples: 16) { t in
            NSNumber(value: base * (1 - 0.55 * sin(t * .pi)))
        }, forKey: "hop.fade")
    }

    /// Squeezes a node to `to` of its height (SceneKit's own scale action is the same on every axis).
    private static func scaleY(from: Float, to: Float, duration: TimeInterval) -> SCNAction {
        SCNAction.customAction(duration: duration) { node, elapsed in
            let t = duration > 0 ? Float(elapsed) / Float(duration) : 1
            node.scale.y = from + (to - from) * min(max(t, 0), 1)
        }
    }

    // MARK: - Temper

    /// How cross a run of pokes has made NOCTIS.
    enum Temper: Int, Comparable {
        case giggle, hey, annoyed, angry, furious
        static func < (a: Temper, b: Temper) -> Bool { a.rawValue < b.rawValue }
    }

    private var anger: Double = 0
    private var lastPoke = Date.distantPast
    private var calm: DispatchWorkItem?
    private var tint: Double = 0
    private let steamLeft = SCNNode(), steamRight = SCNNode()
    private var steam: [SCNParticleSystem] = []

    /// A tap on NOCTIS. The first few make it giggle; keep going and it gets cross, then red in the face with steam coming
    /// out of its sides. Left alone for a couple of seconds, it cools down and forgives you.
    @discardableResult
    func poke() -> Temper {
        let now = Date()
        // Every tap shows: a slow, steady run of taps still gets it red by the fifth or sixth.
        anger = max(0, anger - now.timeIntervalSince(lastPoke) * 0.07) + 0.2
        anger = min(anger, 1.3)
        lastPoke = now
        quirkToken += 1
        calm?.cancel()
        let level: Temper
        switch anger {
        case ..<0.25: level = .giggle
        case ..<0.45: level = .hey
        case ..<0.65: level = .annoyed
        case ..<0.85: level = .angry
        default: level = .furious
        }
        show(level)
        let work = DispatchWorkItem { [weak self] in self?.coolDown() }
        calm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
        return level
    }

    /// Testing mode: NOCTIS in `level`, moving, then cooling down as after real pokes.
    func testTemper(_ level: Temper) {
        anger = [0.1, 0.35, 0.55, 0.75, 1.1][level.rawValue]
        calm?.cancel()
        show(level)
        let work = DispatchWorkItem { [weak self] in self?.coolDown() }
        calm = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6, execute: work)
    }

    /// Testing mode: one of the little things NOCTIS does on its own, now.
    func testQuirk() { quirk() }

    /// Puts NOCTIS in `level` at once, for pictures.
    func showTemper(_ level: Temper) {
        anger = [0.1, 0.35, 0.55, 0.75, 1.1][level.rawValue]
        show(level, still: true)
    }

    private func show(_ level: Temper, still: Bool = false) {
        switch level {
        case .giggle:
            overrideMood(.happy)
            if !still { wiggle(amplitude: 0.07, cycles: 2, duration: 0.42); hop() }
            setTint(0, duration: 0.3)
            setSteam(0)
        case .hey:
            overrideMood(.surprised)
            if !still { wiggle(amplitude: 0.05, cycles: 3, duration: 0.3) }
            setTint(0.16, duration: 0.3)
            setSteam(0)
        case .annoyed:
            overrideMood(.cross(0.3))
            if !still { wiggle(amplitude: 0.06, cycles: 4, duration: 0.32) }
            setTint(0.42, duration: 0.35)
            setSteam(0)
        case .angry:
            overrideMood(.cross(0.7))
            if !still { wiggle(amplitude: 0.08, cycles: 6, duration: 0.4) }
            setTint(0.74, duration: 0.35)
            setSteam(10)
        case .furious:
            overrideMood(.cross(1))
            if !still { wiggle(amplitude: 0.1, cycles: 10, duration: 0.6); stomp() }
            setTint(1, duration: 0.3)
            setSteam(70)
        }
    }

    private func coolDown() {
        let wasCross = anger >= 0.5
        anger = 0
        setSteam(0)
        // Back to marble within about four seconds of the last poke.
        setTint(0, duration: 1.4)
        guard wasCross else { overrideMood(nil); return }
        // A huff: it looks away for a moment before it lets it go.
        overrideMood(.look(x: -0.85, y: -0.25))
        let token = quirkToken
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [weak self] in
            guard let self, self.quirkToken == token else { return }
            self.overrideMood(nil)
        }
    }

    /// Shakes NOCTIS from side to side, dying away.
    private func wiggle(amplitude: Double, cycles: Double, duration: TimeInterval) {
        body.removeAction(forKey: "wiggle")
        let action = SCNAction.customAction(duration: duration) { node, elapsed in
            let t = Double(elapsed) / duration
            node.eulerAngles.z = Float(amplitude * sin(t * cycles * 2 * .pi) * (1 - t))
        }
        body.runAction(.sequence([action, .run { $0.eulerAngles.z = 0 }]), forKey: "wiggle")
    }

    /// A furious little stamp: a squash on the sill.
    private func stomp() {
        guard spin.action(forKey: "stomp") == nil else { return }
        spin.runAction(.sequence([Self.scaleY(from: 1, to: 0.9, duration: 0.07), Self.scaleY(from: 0.9, to: 1.04, duration: 0.1),
                                  Self.scaleY(from: 1.04, to: 1, duration: 0.12)]), forKey: "stomp")
    }

    /// Red in the face: the whole case warms towards red, and glows a little at the top of the scale.
    private func setTint(_ target: Double, duration: TimeInterval) {
        guard let material = Self.printedCase.firstMaterial else { return }
        let from = shownTint
        tint = target
        func apply(_ k: Double) {
            shownTint = k
            material.multiply.contents = UIColor(red: 1, green: CGFloat(1 - 0.66 * k), blue: CGFloat(1 - 0.7 * k), alpha: 1)
            material.emission.contents = UIColor(red: CGFloat(0.32 * k * k), green: CGFloat(0.03 * k * k), blue: CGFloat(0.02 * k * k), alpha: 1)
        }
        tintTimer?.invalidate()
        guard duration > 0, !still else { apply(target); return }
        // A timer, not a scene action: the colour must come back even when no view is drawing this scene (the night
        // screen took over), or NOCTIS would stay red.
        let start = Date()
        // On the main run loop in every mode, so it keeps fading while a page scrolls.
        let timer = Timer(timeInterval: 1.0 / 30, repeats: true) { timer in
            let t = min(1, Date().timeIntervalSince(start) / duration)
            MainActor.assumeIsolated { apply(from + (target - from) * t * t * (3 - 2 * t)) }
            if t >= 1 { timer.invalidate() }
        }
        RunLoop.main.add(timer, forMode: .common)
        tintTimer = timer
    }

    private var tintTimer: Timer?
    /// The tint on the case right now, mid-fade included, so a new fade starts from what is on screen.
    private var shownTint: Double = 0
    private let tinter = SCNNode()

    private func buildSteam() {
        scene.rootNode.addChildNode(tinter)
        for (node, side) in [(steamLeft, Float(-1)), (steamRight, Float(1))] {
            node.position = SCNVector3(side * 4.75, 6.4, -0.6)
            let system = NoctisSteam.system(side: side)
            node.addParticleSystem(system)
            steam.append(system)
            body.addChildNode(node)
        }
    }

    private func setSteam(_ rate: CGFloat) {
        for s in steam { s.birthRate = still ? 0 : rate }
    }

    // MARK: - Quirks

    private var quirkToken = 0

    /// Little things NOCTIS does on its own when nobody is touching it: glances round, blinks twice, stretches, wiggles.
    private func startQuirks() {
        let tick = SCNAction.sequence([.wait(duration: 11, withRange: 9), .run { [weak self] _ in
            DispatchQueue.main.async { self?.quirk() }
        }])
        quirkClock.runAction(.repeatForever(tick))
        scene.rootNode.addChildNode(quirkClock)
    }

    private let quirkClock = SCNNode()

    private func quirk() {
        guard override == nil, anger == 0, !frozen, !launched else { return }
        switch pageMood {
        case .open, .look, .happy: break
        default: return
        }
        quirkToken += 1
        let token = quirkToken
        func later(_ s: Double, _ block: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + s) { [weak self] in
                guard let self, self.quirkToken == token else { return }
                block()
            }
        }
        switch Int.random(in: 0..<6) {
        case 0, 1:
            // A glance to one side, then the other, then back.
            let side = Bool.random() ? 1.0 : -1.0
            overrideMood(.look(x: 0.85 * side, y: 0.15))
            later(1.1) { self.overrideMood(.look(x: -0.6 * side, y: 0.1)) }
            later(2.0) { self.overrideMood(nil) }
        case 2:
            // Two quick blinks.
            if let face {
                let blink = SCNAction.sequence([Self.scaleY(from: 1, to: 0.08, duration: 0.07), Self.scaleY(from: 0.08, to: 1, duration: 0.1)])
                face.runAction(.sequence([blink, .wait(duration: 0.12), blink]))
            }
        case 3:
            // A stretch: up on its toes for a second.
            spin.runAction(.sequence([Self.scaleY(from: 1, to: 1.06, duration: 0.45), .wait(duration: 0.35),
                                      Self.scaleY(from: 1.06, to: 1, duration: 0.3)]))
            overrideMood(.happy)
            later(1.2) { self.overrideMood(nil) }
        case 4:
            wiggle(amplitude: 0.05, cycles: 2, duration: 0.6)
        default:
            // A look up, at whatever it's wearing or at the sky.
            overrideMood(.look(x: 0.1, y: 1))
            later(1.4) { self.overrideMood(nil) }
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
        // A safety net: whatever happened while no view was drawing, NOCTIS is back on its sill when it shows again.
        // Only the resting values are set: a landing that is playing keeps playing over them.
        if on && !launched { settleHome() }
    }

    /// True when a view on screen is drawing NOCTIS now, so the alarm moment will be seen.
    var canBeSeen: Bool {
        views.allObjects.contains { view in
            view.scene === scene && view.window != nil && !view.isHidden && view.alpha > 0.01 && view.bounds.width > 0
        }
    }

    private var alarmToken = 0

    /// An alarm was just set: the eyes close, the time appears on NOCTIS's screen, a tick is drawn under it with a buzz,
    /// NOCTIS hops, and the eyes come back, happy. Timed on the main queue and faded with transactions, not scene actions,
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
            self.hop()
            self.overrideMood(.happy)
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

    // MARK: - Dressing up

    private var season: NoctisSeason?
    private var worn: SCNNode?
    private var beside: SCNNode?

    /// Puts on what NOCTIS wears for `next`, taking off the last thing.
    func dress(for next: NoctisSeason) {
        guard next != season else { return }
        season = next
        worn?.removeFromParentNode()
        beside?.removeFromParentNode()
        let props = NoctisProps.build(next)
        worn = props.worn
        beside = props.beside
        if let worn { body.addChildNode(worn) }
        if let beside { ledge.addChildNode(beside) }
    }

    // MARK: - Off into the night

    private(set) var launched = false

    /// Start sleep: the sill sinks away under NOCTIS and it rises off it, hovering, ready to go up. It stays in the picture:
    /// the night screen fades in over it with NOCTIS in the very same spot and carries the trip on into space.
    ///
    /// Moves are Core Animation tracks over the final values, never scene actions: the nodes hold where they end up at
    /// once, and the tracks only play over them. A view that stops drawing halfway can't leave NOCTIS anywhere odd.
    func liftOff() {
        guard !launched else { return }
        launched = true
        landToken += 1
        quirkToken += 1
        calm?.cancel()
        anger = 0
        setSteam(0)
        setTint(0, duration: 0.25)
        clearScreen()
        overrideMood(.happy)
        spin.removeAllActions()
        spin.removeAllAnimations()
        body.removeAction(forKey: "wiggle")
        body.eulerAngles.z = 0
        ledge.removeAllActions()
        ledge.removeAllAnimations()
        let lift = Double(Self.liftHeight)
        // A little crouch with a shiver, as if winding up, then a spring up off the stone.
        spin.position = SCNVector3(0, Self.liftHeight, 0)
        spin.scale = SCNVector3(1, 1, 1)
        spin.addAnimation(Self.track("position", duration: 0.79) { t in
            let s = t * 0.79
            let x = s < 0.24 ? 0.07 * sin(s * 90) : 0
            let y = s < 0.24 ? 0 : lift * Self.easeOut((s - 0.24) / 0.55)
            return NSValue(scnVector3: SCNVector3(Float(x), Float(y), 0))
        }, forKey: "launch.move")
        spin.addAnimation(Self.track("scale", duration: 0.94) { t in
            let s = t * 0.94
            let y: Double
            switch s {
            case ..<0.2: y = 1 - 0.1 * (s / 0.2)
            case ..<0.24: y = 0.9
            case ..<0.42: y = 0.9 + 0.13 * Self.easeOut((s - 0.24) / 0.18)
            case ..<0.79: y = 1.03
            default: y = 1.03 - 0.03 * Self.easeOut((s - 0.79) / 0.15)
            }
            return NSValue(scnVector3: SCNVector3(1, Float(y), 1))
        }, forKey: "launch.scale")
        // The ledge drops away below.
        ledge.position = SCNVector3(0, -34, 0)
        ledge.opacity = 0
        ledge.addAnimation(Self.track("position", duration: 0.82) { t in
            let s = t * 0.82
            let y = s < 0.22 ? 0 : -34 * Self.easeIn((s - 0.22) / 0.6)
            return NSValue(scnVector3: SCNVector3(0, Float(y), 0))
        }, forKey: "launch.move")
        ledge.addAnimation(Self.track("opacity", duration: 0.82) { t in
            let s = t * 0.82
            return NSNumber(value: s < 0.47 ? 1 : max(0, 1 - (s - 0.47) / 0.35))
        }, forKey: "launch.fade")
    }

    /// How far NOCTIS hovers above where the sill was when the night screen takes over.
    static let liftHeight: Float = 1.2

    private var landToken = 0

    /// Back home after the night: the sill comes back up and NOCTIS drops onto it with a bump. NOCTIS is home the moment
    /// this is called; `animated` plays the drop over that (by default only when a view is drawing the scene).
    func land(animated: Bool? = nil) {
        guard launched else { return }
        launched = false
        landToken += 1
        let token = landToken
        spin.removeAllActions()
        spin.removeAllAnimations()
        ledge.removeAllActions()
        ledge.removeAllAnimations()
        contact.removeAllActions()
        contact.removeAllAnimations()
        clearScreen()
        settleHome()
        let footprint = lastLook.map { CGFloat(0.18 + 0.22 * min($0.stage.spread / 14, 1)) } ?? 0.3
        contact.opacity = footprint
        guard animated ?? (viewsShowing > 0) else {
            overrideMood(nil)
            return
        }
        ledge.addAnimation(Self.track("position", duration: 0.6) { t in
            NSValue(scnVector3: SCNVector3(0, Float(-34 * (1 - Self.easeOut(t))), 0))
        }, forKey: "land.move")
        ledge.addAnimation(Self.track("opacity", duration: 0.35) { t in NSNumber(value: t) }, forKey: "land.fade")
        spin.addAnimation(Self.track("position", duration: 1.0) { t in
            let y = t < 0.45 ? 34 : 34 * (1 - Self.easeIn((t - 0.45) / 0.55))
            return NSValue(scnVector3: SCNVector3(0, Float(y), 0))
        }, forKey: "land.move")
        spin.addAnimation(Self.track("scale", duration: 1.34) { t in
            let s = t * 1.34
            let y: Double
            switch s {
            case ..<1.0: y = 1
            case ..<1.08: y = 1 - 0.12 * ((s - 1.0) / 0.08)
            case ..<1.22: y = 0.88 + 0.15 * Self.easeOut((s - 1.08) / 0.14)
            default: y = 1.03 - 0.03 * Self.easeOut((s - 1.22) / 0.12)
            }
            return NSValue(scnVector3: SCNVector3(1, Float(y), 1))
        }, forKey: "land.scale")
        contact.addAnimation(Self.track("opacity", duration: 1.2) { t in
            let s = t * 1.2
            return NSNumber(value: s < 1.0 ? 0 : Double(footprint) * (s - 1.0) / 0.2)
        }, forKey: "land.fade")
        overrideMood(.surprised)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) { [weak self] in
            guard let self, self.landToken == token else { return }
            Haptics.land()
            self.overrideMood(.happy)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.6) { [weak self] in
            guard let self, self.landToken == token else { return }
            self.overrideMood(nil)
        }
    }

    /// NOCTIS on its sill, as it should be when nothing is moving it.
    private func settleHome() {
        spin.position = SCNVector3(0, 0, 0)
        spin.scale = SCNVector3(1, 1, 1)
        ledge.position = SCNVector3(0, 0, 0)
        ledge.opacity = 1
    }

    /// A keyframe track sampled from `value(t)`, t from 0 to 1, played over whatever the node holds.
    private static func track(_ keyPath: String, duration: TimeInterval, samples: Int = 48,
                              _ value: (Double) -> Any) -> CAKeyframeAnimation {
        let a = CAKeyframeAnimation(keyPath: keyPath)
        a.values = (0...samples).map { value(Double($0) / Double(samples)) }
        a.duration = duration
        a.calculationMode = .linear
        return a
    }
    private static func easeIn(_ t: Double) -> Double { let c = min(max(t, 0), 1); return c * c }
    private static func easeOut(_ t: Double) -> Double { let c = min(max(t, 0), 1); return 1 - (1 - c) * (1 - c) }

    /// The sill, its lip, the footprint and whatever stands beside NOCTIS: they drop away together at Start sleep.
    let ledge = SCNNode()

    // MARK: - The sill

    private func buildSill() {
        for (material, roughness) in [(sillTopMaterial, 0.8), (sillFrontMaterial, 0.9)] {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = Self.stoneImage
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.contentsTransform = SCNMatrix4MakeScale(10, 3, 1)
            material.roughness.contents = roughness
            material.metalness.contents = 0.0
            material.multiply.contents = UIColor(white: 0.9, alpha: 1)
        }
        // The mockup's slab: 240 cm long, 19 cm deep, its top level with NOCTIS's base and its front edge 10 cm in front.
        let depth: CGFloat = 19, frontZ: CGFloat = 10
        let slab = SCNBox(width: 240, height: 60, length: depth, chamferRadius: 0)
        slab.materials = [sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillTopMaterial, sillFrontMaterial]
        let slabNode = SCNNode(geometry: slab)
        slabNode.position = SCNVector3(0, -30, Float(frontZ - depth / 2))
        slabNode.castsShadow = false
        scene.rootNode.addChildNode(ledge)
        ledge.addChildNode(slabNode)
        // The worn edge along the front, in the light's own colour of stone (white in sun, pale blue in rain).
        lipMaterial.lightingModel = .physicallyBased
        lipMaterial.roughness.contents = 0.5
        lipMaterial.metalness.contents = 0.0
        let lip = SCNNode(geometry: SCNBox(width: 240, height: 0.22, length: 0.24, chamferRadius: 0.06))
        lip.geometry?.materials = [lipMaterial]
        lip.position = SCNVector3(0, -0.11, Float(frontZ - 0.12))
        lip.castsShadow = false
        ledge.addChildNode(lip)

        // A faint darkening right where NOCTIS touches the stone, which turns with it and stays put when it hops.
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
        let holder = SCNNode()
        holder.position = SCNVector3(0, 0.02, 0.3)
        holder.addChildNode(contact)
        contactTurn.addChildNode(holder)
        contactTurn.eulerAngles.y = Self.restAngle
        ledge.addChildNode(contactTurn)
    }

    private let lipMaterial = SCNMaterial()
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
        // The mockup's key light is a little round lamp (the sun or the moon, as wide as `spread`): one shadow-casting light
        // whose shadow is softened by that much.
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.castsShadow = true
        keyLight.shadowMode = .forward
        keyLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        keyLight.shadowSampleCount = 24
        keyLight.shadowRadius = 4
        keyLight.shadowBias = 1.5
        keyLight.shadowColor = UIColor(white: 0, alpha: 1)
        keyLight.orthographicScale = 26
        keyLight.zNear = 1
        keyLight.zFar = 260
        keyLight.automaticallyAdjustsShadowProjection = false
        key.light = keyLight
        scene.rootNode.addChildNode(key)

        let fillLight = SCNLight()
        fillLight.type = .directional
        fill.light = fillLight
        fill.position = SCNVector3(18, 6, 20)
        fill.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(fill)

        let rimLight = SCNLight()
        rimLight.type = .directional
        rim.light = rimLight
        rim.position = SCNVector3(16, 10, -22)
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

    /// Lights NOCTIS and its sill for the sky, moving there over `duration` seconds so the change is never seen as a jump.
    func apply(_ look: SkyLook, duration: TimeInterval) {
        let d = look.lightDirection
        let l = look.stage
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .linear)

        key.position = SCNVector3(Float(d.x * 90), Float(d.y * 90), Float(d.z * 90))
        key.look(at: SCNVector3(0, 0, 0))
        key.light?.color = l.key.uiColor
        key.light?.intensity = Self.lumens(l.keyIntensity)
        // A wider light softens the shadow's edge: 2 degrees is a crisp sun, 14 an overcast sky.
        key.light?.shadowRadius = CGFloat(1.5 + l.spread * 1.1)
        fill.light?.color = l.fill.uiColor
        fill.light?.intensity = Self.lumens(l.fillIntensity)
        rim.light?.color = l.rim.uiColor
        rim.light?.intensity = Self.lumens(l.rimIntensity)

        sillTopMaterial.multiply.contents = l.sillTop.uiColor
        sillFrontMaterial.multiply.contents = l.sillFront.uiColor
        sillTopMaterial.roughness.contents = l.sillRoughness
        lipMaterial.diffuse.contents = l.sillLip.uiColor
        // The footprint only matters when the light is wide and the shadow soft.
        contact.opacity = launched ? 0 : CGFloat(0.18 + 0.22 * min(l.spread / 14, 1))
        SCNTransaction.commit()
        scene.lightingEnvironment.intensity = CGFloat(l.environment * 1.6)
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

    private static let stoneImage: UIImage = {
        let n = 1024
        return UIGraphicsImageRenderer(size: CGSize(width: n, height: n), format: imageFormat).image { ctx in
            let c = ctx.cgContext
            c.setFillColor(UIColor.white.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: n, height: n))
            var seed: UInt64 = 7
            func rnd() -> CGFloat {
                seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                return CGFloat(Double(seed >> 11) / Double(1 << 53))
            }
            for _ in 0..<5200 {
                let g = (170 + rnd() * 70) / 255, r = 0.6 + rnd() * 1.6
                c.setFillColor(UIColor(white: g, alpha: 0.3 + rnd() * 0.5).cgColor)
                c.fillEllipse(in: CGRect(x: rnd() * CGFloat(n) - r, y: rnd() * CGFloat(n) - r, width: 2 * r, height: 2 * r))
            }
            for _ in 0..<1400 {
                let r = 0.5 + rnd() * 1.1
                c.setFillColor(UIColor(white: 1, alpha: 0.4 + rnd() * 0.4).cgColor)
                c.fillEllipse(in: CGRect(x: rnd() * CGFloat(n) - r, y: rnd() * CGFloat(n) - r, width: 2 * r, height: 2 * r))
            }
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
            stage.dress(for: Self.season)
            view.isPlaying = !Self.still && !reduceMotion
        } else {
            view.isPlaying = false
            if view.scene === stage.scene { view.scene = nil; stage.viewAttached(false, view: view) }
            return
        }
        if let framing { stage.frame(framing, animated: false) }
        stage.apply(look, duration: reduceMotion ? 0 : duration)
        stage.setMood(mood, freeze: reduceMotion)
        #if DEBUG
        if let level = Demo.anger, let temper = NoctisScene.Temper(rawValue: level) { stage.showTemper(temper) }
        #endif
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

    /// What NOCTIS wears today, unless the owner turned the outfits off.
    static var season: NoctisSeason {
        if let s = TestLab.shared.season { return s }
        #if DEBUG
        if let s = Demo.season { return s }
        if Demo.scenario != nil { return .none }
        #endif
        guard UserDefaults.standard.object(forKey: "noctis.outfits") as? Bool ?? true else { return .none }
        return NoctisSeason.at(Date())
    }
}
