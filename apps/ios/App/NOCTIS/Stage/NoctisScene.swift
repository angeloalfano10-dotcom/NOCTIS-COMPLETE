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
    private static let SW: CGFloat = W - 0.56, SH: CGFloat = H - 0.62
    /// The pose NOCTIS rests in: turned a little so its right side, with the vents, shows.
    static let restAngle: Float = -0.42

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
    private let key = SCNNode()
    private let fill = SCNNode()
    private let rim = SCNNode()
    private let ambient = SCNNode()
    private var environmentGradient: [SkyColor] = []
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
        frame(Framing(screenHeight: 874, floor: 560, modelHeight: 190), animated: false)
    }

    /// Where NOCTIS stands on the page, in points of the view it is drawn in: its base on `floor` (just above the card)
    /// and `modelHeight` tall. The camera stays 150 cm away and 8 degrees up; only its lens and aim change.
    struct Framing: Equatable {
        var screenHeight: Double
        var floor: Double
        var modelHeight: Double
    }

    private var framing: Framing?

    func frame(_ f: Framing, animated: Bool = true) {
        guard f.screenHeight > 100, f != framing else { return }
        if let framing, abs(framing.floor - f.floor) < 1, abs(framing.modelHeight - f.modelHeight) < 1,
           abs(framing.screenHeight - f.screenHeight) < 1 { return }
        framing = f
        let distance: Float = 150
        let pitch: Float = 8 * .pi / 180
        let visible = Float(Self.H) * Float(f.screenHeight / max(f.modelHeight, 40))
        // The base is this far below the middle of the picture; the camera aims that far above it.
        let below = Float(f.floor / f.screenHeight - 0.5) * visible
        let target = SCNVector3(0.35, below / cos(pitch), 0)
        SCNTransaction.begin()
        SCNTransaction.animationDuration = animated ? 0.45 : 0
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
        camera.camera?.fieldOfView = CGFloat(2 * atan(visible / 2 / distance) * 180 / .pi)
        camera.position = SCNVector3(target.x, target.y + distance * sin(pitch), distance * cos(pitch))
        camera.eulerAngles = SCNVector3(-pitch, 0, 0)
        SCNTransaction.commit()
    }

    /// A camera for one widget picture: the same height and tilt as the page's, aimed so NOCTIS's middle lands at `centre`
    /// (fractions of the picture from its top left) and NOCTIS fills `height` of the picture's height.
    func pictureCamera(aspect: Double, centre: (x: Double, y: Double), height: Double) -> SCNNode {
        pictureEye?.removeFromParentNode()
        let distance: Float = 106
        let pitch: Float = 8 * .pi / 180
        let target = SCNVector3(0, Float(Self.H / 2), 0)
        let visibleHeight = Float(Self.H) / Float(max(height, 0.05))
        let visibleWidth = visibleHeight * Float(aspect)
        let dx = Float(0.5 - centre.x) * visibleWidth
        let dy = Float(centre.y - 0.5) * visibleHeight
        let cam = SCNCamera()
        cam.fieldOfView = CGFloat(2 * atan(visibleHeight / 2 / distance) * 180 / .pi)
        cam.projectionDirection = .vertical
        cam.zNear = 5
        cam.zFar = 800
        let node = SCNNode()
        node.camera = cam
        node.eulerAngles = SCNVector3(-pitch, 0, 0)
        node.position = SCNVector3(target.x + dx,
                                   target.y + distance * sin(pitch) + dy * cos(pitch),
                                   target.z + distance * cos(pitch) - dy * sin(pitch))
        scene.rootNode.addChildNode(node)
        pictureEye = node
        return node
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

        let block = SCNNode(geometry: SCNBox(width: W, height: H, length: FD, chamferRadius: 0.24))
        block.geometry?.materials = [plastic]
        block.position = SCNVector3(0, Float(H / 2), Float(FD / 2))
        block.castsShadow = true
        front.addChildNode(block)

        // The screen: a glossy black panel in a thin dark gasket, nearly edge to edge like the real one.
        let SW = Self.SW, SH = Self.SH
        let gasket = SCNPlane(width: SW + 0.08, height: SH + 0.08)
        gasket.cornerRadius = 0.5
        gasket.materials = [Self.matte(0x1B1B1D, roughness: 0.6)]
        let gasketNode = SCNNode(geometry: gasket)
        gasketNode.position = SCNVector3(0, Float(H / 2), Float(FD + 0.004))
        front.addChildNode(gasketNode)

        let screen = SCNPlane(width: SW, height: SH)
        screen.cornerRadius = 0.46
        let glass = SCNMaterial()
        glass.lightingModel = .physicallyBased
        glass.diffuse.contents = UIColor(white: 0.012, alpha: 1)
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
        let glowPlane = SCNPlane(width: 0.11 * SW * 5.2, height: 0.11 * SW * 1.9 * 2.4)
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
            // Seven even slots, the same length, in one neat column.
            for i in 0..<7 {
                details.addChildNode(Self.slot(x: x, y: Float(H * 0.40 + CGFloat(i) * H * 0.30 / 6), z: Float(FD * 0.3),
                                               length: 1.0, height: 0.11, material: deep))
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
        glow.opacity = (next == .closed) ? 0.35 : 0.9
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

    /// The two eyes for a mood, centred on the eyes' line.
    private static func face(for mood: StageMood) -> SCNNode {
        // Upright capsules, nearly twice as tall as wide, the device's own open eyes.
        let ew = 0.105 * SW, eh = ew * 1.9, gap = 0.075 * SW
        let node = SCNNode()
        let white = constant(0xF6EEE6)
        for side: CGFloat in [-1, 1] {
            let cx = side * (gap / 2 + ew / 2)
            let path: UIBezierPath
            var y: CGFloat = 0
            switch mood {
            case .open, .look:
                path = UIBezierPath(roundedRect: CGRect(x: -ew / 2, y: -eh / 2, width: ew, height: eh), cornerRadius: ew / 2)
            case .surprised:
                path = UIBezierPath(ovalIn: CGRect(x: -ew * 0.53, y: -eh * 0.58, width: ew * 1.06, height: eh * 1.16))
            case .sad:
                path = UIBezierPath(ovalIn: CGRect(x: -ew / 2, y: -eh * 0.34, width: ew, height: eh * 0.68))
                y = -eh * 0.2
            case .sleepy:
                path = UIBezierPath(ovalIn: CGRect(x: -ew * 0.52, y: -eh * 0.25, width: ew * 1.04, height: eh * 0.5))
                y = -eh * 0.18
            case .closed:
                let w = ew * 1.18, h = ew * 0.17
                path = UIBezierPath(roundedRect: CGRect(x: -w / 2, y: -h / 2, width: w, height: h), cornerRadius: h / 2)
                y = -eh * 0.1
            case .happy:
                // An upside-down U: the arc of a ring, its ends rounded.
                let arc = UIBezierPath(arcCenter: .zero, radius: ew * 0.55, startAngle: .pi * 0.1, endAngle: .pi * 0.9, clockwise: true)
                let ring = arc.cgPath.copy(strokingWithWidth: ew * 0.26, lineCap: .round, lineJoin: .round, miterLimit: 1)
                path = UIBezierPath(cgPath: ring)
                y = -eh * 0.15
            }
            path.flatness = 0.005
            let shape = SCNShape(path: path, extrusionDepth: 0)
            shape.materials = [white]
            let eye = SCNNode(geometry: shape)
            eye.position = SCNVector3(Float(cx), Float(y), 0.008)
            eye.castsShadow = false
            node.addChildNode(eye)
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
        for (material, roughness) in [(sillTopMaterial, 0.82), (sillFrontMaterial, 0.9)] {
            material.lightingModel = .physicallyBased
            material.diffuse.contents = Self.stoneImage
            material.diffuse.wrapS = .repeat
            material.diffuse.wrapT = .repeat
            material.diffuse.contentsTransform = SCNMatrix4MakeScale(10, 3, 1)
            material.roughness.contents = roughness
            material.metalness.contents = 0.0
            material.multiply.contents = UIColor(white: 0.9, alpha: 1)
        }
        // A long slab of stone, its top level with NOCTIS's base and its front edge 10 cm in front of it.
        let depth: CGFloat = 19, frontZ: CGFloat = 10
        let slab = SCNBox(width: 240, height: 60, length: depth, chamferRadius: 0)
        slab.materials = [sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillFrontMaterial, sillTopMaterial, sillFrontMaterial]
        let slabNode = SCNNode(geometry: slab)
        slabNode.position = SCNVector3(0, -30, Float(frontZ - depth / 2))
        slabNode.castsShadow = false
        scene.rootNode.addChildNode(slabNode)

        // Where NOCTIS touches the stone the light can't reach: a soft dark footprint that turns with it and stays on the
        // sill when it hops, so it never looks pasted on.
        let plane = SCNPlane(width: 15.5, height: 15.5)
        let m = SCNMaterial()
        m.lightingModel = .constant
        m.diffuse.contents = UIColor.black
        m.transparent.contents = Self.contactImage
        m.transparencyMode = .aOne
        m.writesToDepthBuffer = false
        m.isDoubleSided = false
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
        let keyLight = SCNLight()
        keyLight.type = .directional
        keyLight.castsShadow = true
        keyLight.shadowMode = .forward
        keyLight.shadowMapSize = CGSize(width: 2048, height: 2048)
        keyLight.shadowSampleCount = 16
        keyLight.shadowRadius = 4
        keyLight.shadowBias = 1.5
        keyLight.orthographicScale = 26
        keyLight.zNear = 1
        keyLight.zFar = 260
        keyLight.automaticallyAdjustsShadowProjection = false
        key.light = keyLight
        scene.rootNode.addChildNode(key)

        let fillLight = SCNLight()
        fillLight.type = .directional
        fillLight.color = UIColor(red: 1, green: 0.957, blue: 0.918, alpha: 1)
        fill.light = fillLight
        fill.position = SCNVector3(18, 6, 20)
        fill.look(at: SCNVector3(0, 4, 0))
        scene.rootNode.addChildNode(fill)

        let rimLight = SCNLight()
        rimLight.type = .directional
        rim.light = rimLight
        rim.position = SCNVector3(16, 10, -22)
        rim.look(at: SCNVector3(0, 4, 0))
        scene.rootNode.addChildNode(rim)

        let ambientLight = SCNLight()
        ambientLight.type = .ambient
        ambient.light = ambientLight
        scene.rootNode.addChildNode(ambient)
    }

    /// Lights NOCTIS and its sill for the sky, moving there over `duration` seconds so the change is never seen as a jump.
    func apply(_ look: SkyLook, duration: TimeInterval) {
        let d = look.lightDirection
        SCNTransaction.begin()
        SCNTransaction.animationDuration = duration
        SCNTransaction.animationTimingFunction = CAMediaTimingFunction(name: .linear)

        key.position = SCNVector3(Float(d.x * 90), Float(d.y * 90) + 3, Float(d.z * 90))
        key.look(at: SCNVector3(0, 3, 0))
        key.light?.color = look.lightColor.uiColor
        key.light?.intensity = CGFloat(look.lightIntensity * 1250)
        key.light?.shadowRadius = CGFloat(3 + look.shadowSoftness * 13)
        key.light?.shadowColor = UIColor(white: 0, alpha: CGFloat(min(max(look.shadowStrength * 1.15, 0), 0.92)))

        let night = !look.isDay
        fill.light?.intensity = CGFloat(night ? 140 : 260)
        rim.light?.color = night ? UIColor(red: 0.78, green: 0.84, blue: 1, alpha: 1) : UIColor.white
        rim.light?.intensity = CGFloat(look.condition == .storm ? 900 : (night ? 520 : 650))
        ambient.light?.color = look.ambientColor.uiColor
        ambient.light?.intensity = CGFloat(look.ambientIntensity * 900)

        sillTopMaterial.multiply.contents = look.sillTop.uiColor
        sillFrontMaterial.multiply.contents = look.sillFront.uiColor
        sillTopMaterial.roughness.contents = 0.82 - 0.55 * look.sillWetness
        // Under a grey sky there is no sharp shadow, so the footprint does the work; in sun it only darkens the contact.
        contact.opacity = CGFloat(0.42 + 0.3 * (1 - min(look.shadowStrength, 1)))
        SCNTransaction.commit()

        // The screen's glass reflects the sky: redrawn only when the sky has changed enough to see.
        let change = zip(look.gradient, environmentGradient).reduce(0.0) { $0 + abs($1.0.r - $1.1.r) + abs($1.0.g - $1.1.g) + abs($1.0.b - $1.1.b) }
        if environmentGradient.isEmpty || change > 0.05 {
            environmentGradient = look.gradient
            scene.lightingEnvironment.contents = Self.environment(look)
            scene.lightingEnvironment.intensity = look.isDay ? 1.5 : 1.0
        }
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
        // Printed marble plastic, finished smooth: soft highlights and a clear coat that picks up the sky.
        m.roughness.contents = 0.4
        m.metalness.contents = 0.0
        m.clearCoat.contents = 0.65
        m.clearCoatRoughness.contents = 0.14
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
            c.setFillColor(UIColor(red: 0.93, green: 0.928, blue: 0.918, alpha: 1).cgColor)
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
                let g = (95 + rnd() * 60) / 255
                c.setFillColor(UIColor(red: g, green: g, blue: g + 0.012, alpha: 0.55 + rnd() * 0.3).cgColor)
                c.fillPath()
            }
            // Fine flecks, a few a little larger: marble filament, not foam.
            for _ in 0..<700 { shard(rnd() * CGFloat(n), rnd() * CGFloat(n), 0.8 + rnd() * 1.2) }
            for _ in 0..<160 { shard(rnd() * CGFloat(n), rnd() * CGFloat(n), 2 + pow(rnd(), 2) * 3) }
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
            // A clean warm white, faint, and filled right to the middle (a gap there showed as a dark dot between the eyes).
            let colors = [UIColor(red: 1, green: 0.97, blue: 0.93, alpha: 0.26).cgColor,
                          UIColor(red: 1, green: 0.95, blue: 0.9, alpha: 0.08).cgColor,
                          UIColor(red: 1, green: 0.95, blue: 0.9, alpha: 0).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 0.45, 1])!
            ctx.cgContext.drawRadialGradient(gradient, startCenter: CGPoint(x: 128, y: 128), startRadius: 0,
                                             endCenter: CGPoint(x: 128, y: 128), endRadius: 128,
                                             options: [.drawsBeforeStartLocation])
        }
    }()

    /// The sky and the sill, wrapped round NOCTIS, for the glass and the plastic to reflect.
    private static func environment(_ look: SkyLook) -> UIImage {
        UIGraphicsImageRenderer(size: CGSize(width: 256, height: 128), format: imageFormat).image { ctx in
            var colors = look.gradient.map(\.uiColor.cgColor)
            colors.append(look.sillTop.uiColor.cgColor)
            colors.append(look.sillFront.uiColor.cgColor)
            let locations: [CGFloat] = [0, 0.12, 0.25, 0.38, 0.49, 0.51, 1]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: locations)!
            ctx.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: 128), options: [])
            // A long soft light high in the sky, so the glass and the clear coat carry one clean highlight.
            let strip = CGRect(x: 40, y: 14, width: 96, height: 14)
            ctx.cgContext.setFillColor(UIColor(white: 1, alpha: look.isDay ? 0.75 : 0.4).cgColor)
            ctx.cgContext.fill(strip)
        }
    }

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
