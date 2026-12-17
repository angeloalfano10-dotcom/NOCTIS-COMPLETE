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
}

/// NOCTIS in 3D, standing on a stone sill: one scene shared by every page, so it keeps its pose from page to page. Lit by
/// the sky: the key light comes from where the sun or the moon is on the arc, so the shadow falls on the sill away from it.
/// Sizes are in centimetres, the device's own: 8.4 wide, 9 tall, 8.4 deep.
@MainActor
final class NoctisScene {
    static let shared = NoctisScene()

    let scene = SCNScene()
    let camera = SCNNode()

    // The device
    private static let W: CGFloat = 8.4, H: CGFloat = 9.0, FD: CGFloat = 3.9
    private static let RW: CGFloat = 7.7, RD: CGFloat = 4.5
    /// The screen's glass.
    private static let SW: CGFloat = W - 0.74, SH: CGFloat = H - 0.84
    /// The pose NOCTIS rests in: turned a little so its right side, with the vents, shows.
    static let restAngle: Float = -0.5

    private let spin = SCNNode()
    private let body = SCNNode()
    private let front = SCNNode()
    private let eyes = SCNNode()
    private var face: SCNNode?
    private var glow = SCNNode()
    private var mood: StageMood?

    // The sill and the light
    private let sillTopMaterial = SCNMaterial()
    private let sillFrontMaterial = SCNMaterial()
    private let sillFaceMaterial = SCNMaterial()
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
        setMood(.open)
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

    static let cameraDistance: Float = 144
    static let cameraPitch: Float = 8 * .pi / 180
    static let middle = SCNVector3(0, 4.5, 0)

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
        let W = Self.W, H = Self.H, FD = Self.FD, RW = Self.RW, RD = Self.RD
        let plastic = Self.plastic(repeat: 2.25)

        // The rear housing: its side profile, extruded across, with rounded edges.
        let bevel: CGFloat = 0.55
        let profile = Self.roundedPolygon([
            CGPoint(x: 0.75, y: 0), CGPoint(x: 0.75, y: H - 0.3), CGPoint(x: -1.81, y: H - 0.3),
            CGPoint(x: -RD, y: 5.45), CGPoint(x: -RD, y: 0),
        ], radius: 0.5)
        let rearShape = SCNShape(path: profile, extrusionDepth: RW)
        rearShape.chamferRadius = bevel
        rearShape.chamferProfile = Self.roundChamfer
        rearShape.materials = [Self.plastic(repeat: 2)]
        let rear = SCNNode(geometry: rearShape)
        rear.eulerAngles.y = -.pi / 2
        rear.castsShadow = true
        body.addChildNode(rear)

        // The front block: a rounded box leaning back about 12 degrees, its base flat on the sill. The lean is a shear, so
        // the bottom stays level.
        let k = Float(tan(0.21))
        var shear = SCNMatrix4Identity
        shear.m23 = -k
        front.transform = shear
        body.addChildNode(front)

        let block = SCNNode(geometry: SCNBox(width: W, height: H, length: FD, chamferRadius: 0.32))
        block.geometry?.materials = [plastic]
        block.position = SCNVector3(0, Float(H / 2), Float(FD / 2))
        block.castsShadow = true
        front.addChildNode(block)

        // The screen: a glossy black panel in a thin dark gasket, nearly edge to edge like the real one.
        let SW = Self.SW, SH = Self.SH
        let gasket = SCNPlane(width: SW + 0.08, height: SH + 0.08)
        gasket.cornerRadius = 0.54
        gasket.materials = [Self.matte(0x1B1B1D, roughness: 0.6)]
        let gasketNode = SCNNode(geometry: gasket)
        gasketNode.position = SCNVector3(0, Float(H / 2), Float(FD + 0.004))
        front.addChildNode(gasketNode)

        let screen = SCNPlane(width: SW, height: SH)
        screen.cornerRadius = 0.5
        let glass = SCNMaterial()
        glass.lightingModel = .physicallyBased
        glass.diffuse.contents = UIColor(red: 0.012, green: 0.012, blue: 0.016, alpha: 1)
        glass.roughness.contents = 0.08
        glass.metalness.contents = 0.0
        glass.clearCoat.contents = 1.0
        glass.clearCoatRoughness.contents = 0.05
        screen.materials = [glass]
        let screenNode = SCNNode(geometry: screen)
        screenNode.position = SCNVector3(0, Float(H / 2), Float(FD + 0.008))
        front.addChildNode(screenNode)

        // The eyes sit just in front of the glass.
        eyes.position = SCNVector3(0, Float(H / 2 + 0.015 * SH), Float(FD + 0.016))
        front.addChildNode(eyes)
        let glowPlane = SCNPlane(width: 0.13 * SW * 4.0, height: 0.13 * SW * 1.25 * 2.2)
        let glowMaterial = SCNMaterial()
        glowMaterial.lightingModel = .constant
        glowMaterial.diffuse.contents = Self.glowImage
        glowMaterial.blendMode = .add
        glowMaterial.writesToDepthBuffer = false
        glowPlane.materials = [glowMaterial]
        glow = SCNNode(geometry: glowPlane)
        glow.position = SCNVector3(0, 0, 0.004)
        glow.castsShadow = false
        eyes.addChildNode(glow)

        // The sides: nine vent slots near the back and a small slot at the top and bottom near the front.
        let deep = Self.constant(0x0C0C0D)
        let details = SCNNode()
        for side: CGFloat in [-1, 1] {
            let x = Float(side * (W / 2 + 0.005))
            for i in 0..<9 {
                details.addChildNode(Self.slot(x: x, y: Float(H * 0.42 + CGFloat(i) * H * 0.30 / 8), z: Float(FD * 0.22),
                                               length: 0.42, height: 0.15, material: deep))
            }
            details.addChildNode(Self.slot(x: x, y: Float(H * 0.83), z: Float(FD * 0.74), length: 0.3, height: 0.13, material: deep))
            details.addChildNode(Self.slot(x: x, y: Float(H * 0.17), z: Float(FD * 0.74), length: 0.3, height: 0.13, material: deep))
        }
        // The microphone hole on top.
        let mic = SCNNode(geometry: SCNCylinder(radius: 0.08, height: 0.01))
        mic.geometry?.materials = [deep]
        mic.position = SCNVector3(0, Float(H + 0.004), Float(FD * 0.5))
        details.addChildNode(mic)
        front.addChildNode(details.flattenedClone())

        // The back: 12 by 10 speaker holes and the round USB-C socket.
        let back = SCNNode()
        let backZ = Float(-RD - 0.004)
        let hole = SCNPlane(width: 0.13, height: 0.13)
        hole.cornerRadius = 0.065
        hole.materials = [deep]
        for i in 0..<12 {
            for j in 0..<10 {
                let n = SCNNode(geometry: hole)
                n.position = SCNVector3(Float(-2.1 + Double(i) * 0.38), Float(2.1 + Double(j) * 0.28), backZ)
                n.eulerAngles.y = .pi
                back.addChildNode(n)
            }
        }
        let usb = SCNNode(geometry: SCNCylinder(radius: 0.5, height: 0.25))
        usb.geometry?.materials = [Self.matte(0x0B0B0C, roughness: 0.5)]
        usb.eulerAngles.x = .pi / 2
        usb.position = SCNVector3(Float(-(RW / 2 - 1.0)), 1.0, backZ - 0.05)
        back.addChildNode(usb)
        body.addChildNode(back.flattenedClone())

        // Spin round the middle of the device's footprint.
        body.position = SCNVector3(0, 0, 0.3)
    }

    private static func slot(x: Float, y: Float, z: Float, length: CGFloat, height: CGFloat, material: SCNMaterial) -> SCNNode {
        let box = SCNBox(width: 0.06, height: height, length: length, chamferRadius: min(height, length) / 2.2)
        box.materials = [material]
        let node = SCNNode(geometry: box)
        node.position = SCNVector3(x, y, z)
        return node
    }

    // MARK: - The eyes

    func setMood(_ next: StageMood) {
        guard next != mood else { return }
        let old = mood
        mood = next
        var dx: Float = 0, dy: Float = 0
        if case let .look(x, y) = next { dx = Float(x) * 0.5; dy = Float(y) * 0.38 }
        SCNTransaction.begin()
        SCNTransaction.animationDuration = still ? 0 : 0.35
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        eyes.position.x = dx
        eyes.position.z = Float(Self.FD + 0.016)
        glow.opacity = CGFloat(glowLevel) * ((next == .closed) ? 0.4 : 1)
        SCNTransaction.commit()

        // Looking somewhere else is the same eyes moving; any other change draws the new shape and crossfades to it.
        if let old, Self.shapeKey(old) == Self.shapeKey(next) {
            face?.position.y = dy
            return
        }
        let newFace = Self.face(for: next)
        newFace.position.y = dy
        Self.showRims(in: newFace, glow: glowLevel)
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
        }
    }

    private static func blinks(_ mood: StageMood) -> Bool {
        switch mood {
        case .open, .look, .surprised, .sad: return true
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

    /// The two eyes for a mood, centred on the eyes' line, as the mockup drew them: soft white ovals 13% of the screen's
    /// width and a quarter taller than wide, each in a thin dark rim that reads as the screen's own edge round the light.
    private static func face(for mood: StageMood) -> SCNNode {
        let ew = 0.13 * SW, eh = ew * 1.25, gap = 0.08 * SW
        let node = SCNNode()
        let white = constant(0xF7F7F5)
        let rimMaterial = constant(0x2A2A2A)
        func pill(_ w: CGFloat, _ h: CGFloat) -> UIBezierPath {
            UIBezierPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: min(w, h) / 2)
        }
        func oval(_ w: CGFloat, _ h: CGFloat) -> UIBezierPath {
            UIBezierPath(ovalIn: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        }
        for side: CGFloat in [-1, 1] {
            let cx = side * (gap / 2 + ew / 2)
            var y: CGFloat = 0
            var paths: (rim: UIBezierPath?, eye: UIBezierPath)
            switch mood {
            case .open, .look:
                paths = (pill(ew + 0.07, eh + 0.07), pill(ew, eh))
            case .surprised:
                paths = (oval(ew * 1.06 + 0.09, eh * 1.16 + 0.09), oval(ew * 1.06, eh * 1.16))
            case .sad:
                paths = (oval(ew + 0.09, eh * 0.68 + 0.09), oval(ew, eh * 0.68))
                y = -eh * 0.2
            case .sleepy:
                paths = (oval(ew * 1.04 + 0.09, eh * 0.5 + 0.09), oval(ew * 1.04, eh * 0.5))
                y = -eh * 0.18
            case .closed:
                paths = (pill(ew * 1.25, ew * 0.24), pill(ew * 1.18, ew * 0.17))
                y = -eh * 0.1
            case .happy:
                // An upside-down U: the arc of a ring, its ends rounded.
                let arc = UIBezierPath(arcCenter: .zero, radius: ew * 0.55, startAngle: .pi * 0.1, endAngle: .pi * 0.9, clockwise: true)
                let ring = arc.cgPath.copy(strokingWithWidth: ew * 0.26, lineCap: .round, lineJoin: .round, miterLimit: 1)
                paths = (nil, UIBezierPath(cgPath: ring))
                y = -eh * 0.15
            }
            for (path, material, z, name) in [(paths.rim, rimMaterial, CGFloat(0.012), "rim"), (paths.eye, white, CGFloat(0.016), "eye")] {
                guard let path else { continue }
                path.flatness = 0.004
                let shape = SCNShape(path: path, extrusionDepth: 0)
                shape.materials = [material]
                let eye = SCNNode(geometry: shape)
                eye.name = name
                eye.position = SCNVector3(Float(cx), Float(y), Float(z))
                eye.castsShadow = false
                node.addChildNode(eye)
            }
        }
        return node
    }

    // MARK: - Touch

    /// While a finger drags across the page: NOCTIS turns with it, and its eyes follow.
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

    /// A tap: a small hop, landing back on the sill.
    func hop() {
        guard spin.action(forKey: "hop") == nil else { return }
        let up = SCNAction.moveBy(x: 0, y: 1.1, z: 0, duration: 0.17)
        up.timingMode = .easeOut
        let down = SCNAction.moveBy(x: 0, y: -1.1, z: 0, duration: 0.2)
        down.timingMode = .easeIn
        let squash = SCNAction.sequence([Self.scaleY(from: 1, to: 0.95, duration: 0.06), Self.scaleY(from: 0.95, to: 1, duration: 0.12)])
        spin.runAction(.sequence([up, down, squash]), forKey: "hop")
        // The footprint fades as NOCTIS leaves the stone and comes back as it lands.
        let base = contact.opacity
        contact.runAction(.sequence([.fadeOpacity(to: base * 0.45, duration: 0.17), .fadeOpacity(to: base, duration: 0.2)]))
    }

    /// Squeezes a node to `to` of its height (SceneKit's own scale action is the same on every axis).
    private static func scaleY(from: Float, to: Float, duration: TimeInterval) -> SCNAction {
        SCNAction.customAction(duration: duration) { node, elapsed in
            let t = duration > 0 ? Float(elapsed) / Float(duration) : 1
            node.scale.y = from + (to - from) * min(max(t, 0), 1)
        }
    }

    // MARK: - The sill

    private func buildSill() {
        // The mockup drew its sill flat, in set colours, with NOCTIS's shadow on it. Lit by the scene, the stone came out half
        // as bright under grey skies and burnt white at noon, so it is unlit here: its own colour (the stone's speckle times
        // the sky's sill colour), and the shadow is laid over it by a shadow-only sheet.
        for material in [sillTopMaterial, sillFrontMaterial, sillFaceMaterial] {
            material.lightingModel = .constant
            material.diffuse.contents = UIColor.black
            material.emission.contents = Self.stoneImage
            material.emission.wrapS = .repeat
            material.emission.wrapT = .repeat
            material.emission.contentsTransform = SCNMatrix4MakeScale(10, 3, 1)
            material.multiply.contents = UIColor(white: 0.9, alpha: 1)
        }
        // The mockup's slab: 240 cm long, 19 cm deep, its top level with NOCTIS's base and its front edge 10 cm in front.
        let depth: CGFloat = 19, frontZ: CGFloat = 10
        let slab = SCNBox(width: 240, height: 60, length: depth, chamferRadius: 0)
        slab.materials = [sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillTopMaterial, sillFrontMaterial]
        let slabNode = SCNNode(geometry: slab)
        slabNode.position = SCNVector3(0, -30, Float(frontZ - depth / 2))
        slabNode.castsShadow = false
        scene.rootNode.addChildNode(slabNode)
        // The mockup's light band down the front edge, 0.8 cm (20 points) tall, before the darker stone below.
        let face = SCNNode(geometry: SCNPlane(width: 240, height: 0.8))
        face.geometry?.materials = [sillFaceMaterial]
        face.position = SCNVector3(0, -0.4, Float(frontZ) + 0.005)
        face.castsShadow = false
        scene.rootNode.addChildNode(face)
        // The shadow: a sheet just over the top that draws nothing but the shadow falling on it, at the mockup's strength
        // (the shaded stone about 0.72 of the lit).
        let catcher = SCNMaterial()
        catcher.lightingModel = .shadowOnly
        catcher.writesToDepthBuffer = false
        let sheet = SCNNode(geometry: SCNPlane(width: 240, height: depth))
        sheet.geometry?.materials = [catcher]
        sheet.eulerAngles.x = -.pi / 2
        sheet.position = SCNVector3(0, 0.01, Float(frontZ - depth / 2))
        sheet.castsShadow = false
        sheet.opacity = 0.3
        sheet.renderingOrder = 4
        scene.rootNode.addChildNode(sheet)
        // The worn edge along the front, in the light's own colour of stone (white in sun, pale blue in rain).
        lipMaterial.lightingModel = .physicallyBased
        lipMaterial.roughness.contents = 0.5
        lipMaterial.metalness.contents = 0.0
        let lip = SCNNode(geometry: SCNBox(width: 240, height: 0.22, length: 0.24, chamferRadius: 0.06))
        lip.geometry?.materials = [lipMaterial]
        lip.position = SCNVector3(0, -0.11, Float(frontZ - 0.12))
        lip.castsShadow = false
        scene.rootNode.addChildNode(lip)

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
        scene.rootNode.addChildNode(contactTurn)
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
    /// render page's filmic tone curve, which softens bright light: strong lights are scaled down a little more. Set against the
    /// mockup's pictures on the Mac: at 0.78 NOCTIS came out a fifth darker than the mockup in every weather.
    private static func lumens(_ v: Double) -> CGFloat {
        CGFloat(v * 318 * 0.92 / (1 + max(0, v - 2.5) * 0.06))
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

        // The stone image is nearly white, so the colours land within a few percent of the mockup's.
        sillTopMaterial.multiply.contents = l.sillTop.uiColor
        sillFrontMaterial.multiply.contents = l.sillFront.uiColor
        sillFaceMaterial.multiply.contents = l.sillTop.mixed(with: l.sillFront, 0.12).uiColor
        lipMaterial.diffuse.contents = l.sillLip.uiColor
        // The footprint only matters when the light is wide and the shadow soft.
        contact.opacity = CGFloat(0.18 + 0.22 * min(l.spread / 14, 1))
        glow.opacity = CGFloat(l.glow) * (mood == .closed ? 0.4 : 1)
        SCNTransaction.commit()
        scene.lightingEnvironment.intensity = CGFloat(l.environment * 2.3)
        if abs(glowLevel - l.glow) > 0.01 {
            glowLevel = l.glow
            if let face { Self.showRims(in: face, glow: glowLevel) }
        }
        lastLook = look
    }

    private var glowLevel: Double = 0

    /// The dark rim round each eye shows by day; at night the eyes glow and the rim would look like a hole in the light.
    private static func showRims(in face: SCNNode, glow: Double) {
        for node in face.childNodes where node.name == "rim" { node.opacity = glow > 0.05 ? 0 : 1 }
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

    private static let roundChamfer: UIBezierPath = {
        let p = UIBezierPath()
        p.move(to: CGPoint(x: 0, y: 1))
        p.addArc(withCenter: CGPoint(x: 1, y: 1), radius: 1, startAngle: .pi, endAngle: .pi * 1.5, clockwise: true)
        p.flatness = 0.02
        return p
    }()

    /// A closed polygon with its corners rounded.
    private static func roundedPolygon(_ points: [CGPoint], radius: CGFloat) -> UIBezierPath {
        let path = CGMutablePath()
        let n = points.count
        let start = CGPoint(x: (points[0].x + points[n - 1].x) / 2, y: (points[0].y + points[n - 1].y) / 2)
        path.move(to: start)
        for i in 0..<n {
            path.addArc(tangent1End: points[i], tangent2End: points[(i + 1) % n], radius: radius)
        }
        path.closeSubpath()
        let bezier = UIBezierPath(cgPath: path)
        bezier.flatness = 0.02
        return bezier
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

    /// The soft light the eyes throw on the glass around them.
    private static let glowImage: UIImage = {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 256), format: imageFormat).image { ctx in
            // Filled right to the middle: a gap there showed as a dark dot between the eyes.
            // White, as the mockup's: a warm tint turned brown on the black glass.
            // Tighter and brighter at the middle than before: the mockup's glow hugs the eyes.
            let colors = [UIColor(red: 0.98, green: 0.98, blue: 0.97, alpha: 0.62).cgColor,
                          UIColor(red: 0.96, green: 0.96, blue: 0.95, alpha: 0.2).cgColor,
                          UIColor(red: 0.95, green: 0.95, blue: 0.95, alpha: 0).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.32, 0.8])!
            ctx.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                             endCenter: CGPoint(x: 128, y: 128), endRadius: 128,
                                             options: [.drawsBeforeStartLocation])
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
            }
            view.isPlaying = !Self.still
        } else {
            view.isPlaying = false
            if view.scene === stage.scene { view.scene = nil }
            return
        }
        if let framing { stage.frame(framing) }
        stage.apply(look, duration: duration)
        stage.setMood(mood)
    }

    /// The demo draws NOCTIS without its idle animations, so the screenshot tests find the app idle.
    private static var still: Bool {
        #if DEBUG
        return Demo.scenario != nil
        #else
        return false
        #endif
    }

    static func dismantleUIView(_ view: SCNView, coordinator: ()) {
        view.isPlaying = false
        view.scene = nil
    }
}
