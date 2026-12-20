import CoreImage
import Vision
import UIKit

/// "Câmera nas mãos 360°": o quadro gira em 3D seguindo as suas mãos. Mão para o lado inclina a imagem para o lado,
/// para cima/baixo inclina para frente/trás, as duas mãos giram como um volante, e um gesto rápido para o lado
/// dá uma volta inteira de 360°. Sem mãos na tela, volta devagar para o normal.
/// Usado ao vivo na câmera (o arquivo gravado já sai com o efeito) e como estilo "st_maos" na edição.
final class HandCam: @unchecked Sendable {
    private let lock = NSLock()
    private var lastT: Double?
    private var frameN = 0
    // alvo vindo das mãos (−1…1) e valores suavizados
    private var target = (x: 0.0, y: 0.0, roll: 0.0, seen: false)
    private var lastSeenT = -10.0
    private var x = 0.0, y = 0.0, roll = 0.0
    private var prevHandX: Double?
    private var spin = 0.0, spinVel = 0.0
    private var zoom = 1.0
    var intensity: Double = 1

    func debugSpin(_ v: Double) { lock.lock(); spinVel = v; lock.unlock() }
    func reset() { lock.lock(); lastT = nil; x = 0; y = 0; roll = 0; spin = 0; spinVel = 0; prevHandX = nil; zoom = 1; lock.unlock() }

    /// detecta as mãos num quadro pequeno (rápido o bastante para a câmera ao vivo)
    private func detect(_ img: CIImage) -> (x: Double, y: Double, roll: Double?)? {
        let e = img.extent
        let s = 320 / max(e.width, e.height)
        let small = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
        let req = VNDetectHumanHandPoseRequest(); req.maximumHandCount = 2
        try? VNImageRequestHandler(ciImage: small, options: [:]).perform([req])
        let hands: [CGPoint] = (req.results ?? []).compactMap { h in
            let ids: [VNHumanHandPoseObservation.JointName] = [.wrist, .middleMCP, .indexMCP, .littleMCP]
            let pts = ids.compactMap { try? h.recognizedPoint($0) }.filter { $0.confidence > 0.3 }
            guard pts.count >= 2 else { return nil }
            return CGPoint(x: pts.map(\.location.x).reduce(0, +) / CGFloat(pts.count), y: pts.map(\.location.y).reduce(0, +) / CGFloat(pts.count))
        }
        guard !hands.isEmpty else { return nil }
        let cx = hands.map(\.x).reduce(0, +) / CGFloat(hands.count), cy = hands.map(\.y).reduce(0, +) / CGFloat(hands.count)
        var r: Double? = nil
        if hands.count == 2 {
            let (a, b) = hands[0].x < hands[1].x ? (hands[0], hands[1]) : (hands[1], hands[0])
            r = Double(atan2(b.y - a.y, b.x - a.x))          // mãos como um volante
        }
        return (Double(cx) * 2 - 1, Double(cy) * 2 - 1, r)
    }

    func apply(_ img: CIImage, t: Double) -> CIImage {
        let e = img.extent
        lock.lock(); defer { lock.unlock() }
        var dt = lastT.map { t - $0 } ?? 1 / 30
        if dt < 0 || dt > 0.5 { dt = 1 / 30; prevHandX = nil }
        lastT = t
        frameN += 1
        if frameN % 2 == 1 || dt > 0.07 {
            if let h = detect(img) {
                target = (h.x, h.y, h.roll ?? 0, true); lastSeenT = t
                // gesto rápido para o lado: dá a volta
                if let px = prevHandX {
                    let v = (h.x - px) / max(dt * 2, 1 / 60)
                    if abs(v) > 3.2 && abs(spinVel) < 200 { spinVel += (v > 0 ? 1 : -1) * 520 }
                }
                prevHandX = h.x
            } else if t - lastSeenT > 0.6 { target = (0, 0, 0, false); prevHandX = nil }
        }
        // suavização (sem tremer) e volta inteira com atrito, parando certinho em 0°
        let k = 1 - exp(-dt * 6)
        x += (target.x - x) * k; y += (target.y - y) * k; roll += (target.roll - roll) * k
        spin += spinVel * dt
        spinVel *= exp(-dt * 1.6)
        if abs(spinVel) < 60 {
            let near = (spin / 360).rounded() * 360
            spin += (near - spin) * (1 - exp(-dt * 5)); spinVel = 0
        }
        zoom += ((target.seen ? 1.08 : 1.0) - zoom) * k

        let yaw = (x * 38 + spin) * .pi / 180 * intensity
        let pitch = (-y * 24) * .pi / 180 * intensity
        let rollA = max(-0.9, min(0.9, roll)) * 0.8 * intensity + x * 0.06
        if abs(yaw) < 0.002 && abs(pitch) < 0.002 && abs(rollA) < 0.002 && abs(zoom - 1) < 0.002 { return img }

        // cantos do quadro girados em 3D e projetados (perspectiva)
        let W = e.width, H = e.height, f = Double(max(W, H)) * 1.5
        let sc = 0.86 * zoom
        func proj(_ px: Double, _ py: Double) -> CGPoint {
            var X = px * sc, Y = py * sc, Z = 0.0
            // giro (volante)
            let cr = cos(rollA), sr = sin(rollA)
            (X, Y) = (X * cr - Y * sr, X * sr + Y * cr)
            // inclinação para frente/trás
            let cp = cos(pitch), sp = sin(pitch)
            (Y, Z) = (Y * cp - Z * sp, Y * sp + Z * cp)
            // para os lados (e a volta de 360°)
            let cy = cos(yaw), sy = sin(yaw)
            (X, Z) = (X * cy + Z * sy, -X * sy + Z * cy)
            let d = f / max(f * 0.2, f + Z)
            return CGPoint(x: Double(e.midX) + X * d, y: Double(e.midY) + Y * d)
        }
        let hw = Double(W) / 2, hh = Double(H) / 2
        let tl = proj(-hw, hh), tr = proj(hw, hh), bl = proj(-hw, -hh), br = proj(hw, -hh)
        let card = img.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: tl), "inputTopRight": CIVector(cgPoint: tr),
            "inputBottomLeft": CIVector(cgPoint: bl), "inputBottomRight": CIVector(cgPoint: br),
        ])
        // atrás: o próprio vídeo ampliado, desfocado e escuro (sem bordas pretas)
        let bgS: CGFloat = 0.25
        let back = img.transformed(by: CGAffineTransform(scaleX: bgS, y: bgS)).clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 14])
            .transformed(by: CGAffineTransform(scaleX: 1 / bgS * 1.15, y: 1 / bgS * 1.15).concatenating(CGAffineTransform(translationX: -W * 0.075, y: -H * 0.075)))
            .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.3])
            .cropped(to: e)
        // sombra suave do cartão
        let shadow = card.applyingFilter("CIColorMatrix", parameters: [
            "inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0),
            "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 0.55)])
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: 22]).transformed(by: CGAffineTransform(translationX: 0, y: -16))
        return card.composited(over: shadow.composited(over: back)).cropped(to: e)
    }
}
