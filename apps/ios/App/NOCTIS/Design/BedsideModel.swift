import SceneKit
import SwiftUI
import NoctisCore

/// The bundled export uses metres, Y up, with the screen facing +Z.
/// Cache geometry and textures, but give each screen its own animation nodes.
@MainActor
struct BedsideModel: UIViewRepresentable {
    let pose: EyePose

    private static let source: SCNScene? = {
        guard let url = Bundle.main.url(forResource: "NOCTIS", withExtension: "usdz") else { return nil }
        return try? SCNScene(url: url, options: nil)
    }()

    static var available: Bool { source != nil }

    final class Rig {
        let turntable = SCNNode()
        var eyes: [(node: SCNNode, center: SCNVector3, width: Float)] = []
    }

    func makeCoordinator() -> Rig { Rig() }

    func makeUIView(context: Context) -> SCNView {
        let view = SCNView(frame: .zero)
        view.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.antialiasingMode = .multisampling4X
        let scene = SCNScene()
        guard let model = Self.source?.rootNode.clone() else { return view }
        let rig = context.coordinator
        let (low, high) = model.boundingBox
        let size = max(high.x - low.x, high.y - low.y, high.z - low.z, 0.0001)
        model.pivot = SCNMatrix4MakeTranslation((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        model.scale = SCNVector3(1 / size, 1 / size, 1 / size)
        rig.turntable.addChildNode(model)
        scene.rootNode.addChildNode(rig.turntable)

        // The exporter bakes the transforms into the mesh vertices.
        // Match the two ovals and their rims, excluding the housing and vents.
        model.enumerateChildNodes { node, _ in
            guard let geometry = node.geometry else { return }
            let (a, b) = geometry.boundingBox
            let w = b.x - a.x, h = b.y - a.y
            guard w > 0.09 * size, w < 0.15 * size, h > 1.2 * w, h < 1.6 * w,
                  b.z - a.z < 0.4 * w, a.z > 0 else { return }
            let center = SCNVector3((a.x+b.x)/2, (a.y+b.y)/2, (a.z+b.z)/2)
            rig.eyes.append((node, center, w))
        }
        if rig.eyes.count == 4 {
            for eye in rig.eyes {
                let c = eye.center
                eye.node.pivot = SCNMatrix4MakeTranslation(c.x, c.y, c.z)
                eye.node.position = c
            }
        } else {
            rig.eyes.removeAll()
        }
        let camera = SCNNode()
        camera.camera = SCNCamera()
        camera.camera?.fieldOfView = 19
        camera.position = SCNVector3(0, 0.62, 4.65)
        camera.look(at: SCNVector3Zero)
        scene.rootNode.addChildNode(camera)
        func light(_ type: SCNLight.LightType, _ power: CGFloat, _ x: Float, _ y: Float) {
            let node = SCNNode()
            node.light = SCNLight()
            node.light?.type = type
            node.light?.intensity = power
            node.eulerAngles = SCNVector3(x, y, 0)
            scene.rootNode.addChildNode(node)
        }
        light(.ambient, 530, 0, 0)
        light(.directional, 880, -0.75, -0.55)
        light(.directional, 420, -0.3, 1.45)
        view.scene = scene
        view.pointOfView = camera
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let rig = context.coordinator
        SCNTransaction.begin()
        SCNTransaction.disableActions = true
        rig.turntable.eulerAngles.y = -0.56 + Float(pose.lookX) * 0.16
        rig.turntable.position.y = -Float(pose.lift) * 0.035
        for eye in rig.eyes {
            let c = eye.center
            let dy = -Float(pose.lookY * 0.24 + pose.lift * 0.4) * eye.width
            let height = Float(max(0.06, pose.open * pose.squash))
            eye.node.scale = SCNVector3(Float(2 - pose.squash), height, height)
            eye.node.position = SCNVector3(c.x + Float(pose.lookX) * eye.width * 0.46,
                                           c.y + dy, c.z - dy * 0.213)
        }
        SCNTransaction.commit()
    }
}
