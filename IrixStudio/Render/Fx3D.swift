import UIKit
import SceneKit

/// Objetos 3D de verdade (esfera cromada, rosquinha, cubo e robozinho), desenhados pelo motor 3D do iPhone
/// em quadros girando, com fundo transparente, para entrar na explosão de elementos e na ponta do dedo.
enum Fx3D {
    private static var cache: [String: [UIImage]] = [:]
    private static let lock = NSLock()

    /// `frames` quadros de uma volta completa
    static func frames(_ kind: String, color: UIColor, size: CGFloat, frames n: Int = 16) -> [UIImage] {
        let key = "\(kind)-\(color.description)-\(Int(size))-\(n)"
        lock.lock(); if let c = cache[key] { lock.unlock(); return c }; lock.unlock()
        guard let dev = MTLCreateSystemDefaultDevice() else { return [] }
        let scene = SCNScene()
        scene.background.contents = UIColor.clear
        scene.lightingEnvironment.contents = environment()
        scene.lightingEnvironment.intensity = 1.6
        let cam = SCNNode(); cam.camera = SCNCamera(); cam.camera?.fieldOfView = 32
        cam.position = SCNVector3(0, 0.2, 4.2); cam.look(at: SCNVector3(0, 0, 0))
        scene.rootNode.addChildNode(cam)
        let key1 = SCNNode(); key1.light = SCNLight(); key1.light?.type = .directional; key1.light?.intensity = 900
        key1.eulerAngles = SCNVector3(-0.7, 0.6, 0); scene.rootNode.addChildNode(key1)
        let amb = SCNNode(); amb.light = SCNLight(); amb.light?.type = .ambient; amb.light?.intensity = 250; scene.rootNode.addChildNode(amb)
        let obj = node(kind, color: color)
        scene.rootNode.addChildNode(obj)
        let r = SCNRenderer(device: dev, options: nil)
        r.scene = scene; r.pointOfView = cam
        var out: [UIImage] = []
        for i in 0..<n {
            let a = Float(i) / Float(n) * 2 * .pi
            if kind == "robo" { obj.eulerAngles = SCNVector3(0.08, sin(a) * 0.6, sin(a * 2) * 0.05) }
            else { obj.eulerAngles = SCNVector3(0.5 + sin(a) * 0.2, a, 0.3) }
            out.append(r.snapshot(atTime: 0, with: CGSize(width: size, height: size), antialiasingMode: .multisampling4X))
        }
        lock.lock(); cache[key] = out; lock.unlock()
        return out
    }

    private static func mat(_ c: UIColor, metal: CGFloat, rough: CGFloat) -> SCNMaterial {
        let m = SCNMaterial()
        m.lightingModel = .physicallyBased
        m.diffuse.contents = c; m.metalness.contents = metal; m.roughness.contents = rough
        return m
    }

    private static func node(_ kind: String, color: UIColor) -> SCNNode {
        switch kind {
        case "esfera":
            let g = SCNSphere(radius: 0.9); g.segmentCount = 64
            g.materials = [mat(UIColor(white: 0.92, alpha: 1), metal: 1, rough: 0.08)]
            return SCNNode(geometry: g)
        case "rosquinha":
            let g = SCNTorus(ringRadius: 0.75, pipeRadius: 0.36); g.ringSegmentCount = 64; g.pipeSegmentCount = 32
            g.materials = [mat(color, metal: 0.2, rough: 0.22)]
            return SCNNode(geometry: g)
        case "cubo":
            let g = SCNBox(width: 1.2, height: 1.2, length: 1.2, chamferRadius: 0.16)
            g.materials = [mat(color, metal: 0.1, rough: 0.35)]
            return SCNNode(geometry: g)
        default:
            // robozinho: corpo, cabeça, olhos, antena e bracinhos
            let root = SCNNode()
            let body = SCNNode(geometry: SCNBox(width: 1.1, height: 0.8, length: 0.7, chamferRadius: 0.18)); body.position = SCNVector3(0, -0.55, 0)
            let head = SCNNode(geometry: SCNBox(width: 1.3, height: 0.95, length: 0.9, chamferRadius: 0.24)); head.position = SCNVector3(0, 0.45, 0)
            for n in [body, head] { n.geometry?.materials = [mat(color, metal: 0.15, rough: 0.3)] }
            let dark = mat(UIColor(white: 0.08, alpha: 1), metal: 0.3, rough: 0.2)
            for x: Float in [-0.3, 0.3] {
                let eye = SCNNode(geometry: SCNBox(width: 0.22, height: 0.28, length: 0.05, chamferRadius: 0.06)); eye.geometry?.materials = [dark]
                eye.position = SCNVector3(x, 0.5, 0.46); root.addChildNode(eye)
                let arm = SCNNode(geometry: SCNCapsule(capRadius: 0.11, height: 0.6)); arm.geometry?.materials = [mat(color, metal: 0.15, rough: 0.3)]
                arm.position = SCNVector3(x * 2.3, -0.5, 0); arm.eulerAngles = SCNVector3(0, 0, x > 0 ? 0.5 : -0.5); root.addChildNode(arm)
            }
            let ant = SCNNode(geometry: SCNCylinder(radius: 0.04, height: 0.35)); ant.geometry?.materials = [dark]; ant.position = SCNVector3(0, 1.08, 0)
            let ball = SCNNode(geometry: SCNSphere(radius: 0.1)); ball.geometry?.materials = [mat(.white, metal: 0.6, rough: 0.2)]; ball.position = SCNVector3(0, 1.3, 0)
            for n in [body, head, ant, ball] { root.addChildNode(n) }
            root.scale = SCNVector3(0.85, 0.85, 0.85)
            return root
        }
    }

    /// luz de estúdio para o reflexo do cromado
    private static func environment() -> UIImage {
        let size = CGSize(width: 256, height: 128)
        return UIGraphicsImageRenderer(size: size).image { ctx in
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 1, alpha: 1).cgColor, UIColor(white: 0.55, alpha: 1).cgColor, UIColor(white: 0.08, alpha: 1).cgColor] as CFArray, locations: [0, 0.45, 1])!
            ctx.cgContext.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: size.height), options: [])
            UIColor(red: 1, green: 0.6, blue: 0.3, alpha: 1).setFill(); UIBezierPath(rect: CGRect(x: 30, y: 40, width: 50, height: 20)).fill()
            UIColor(red: 0.4, green: 0.6, blue: 1, alpha: 1).setFill(); UIBezierPath(rect: CGRect(x: 170, y: 50, width: 60, height: 16)).fill()
        }
    }
}
