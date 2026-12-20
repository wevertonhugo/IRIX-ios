import CoreImage
import Vision
import UIKit

/// "Câmera nas mãos 180°": o quadro gira em 3D seguindo as suas mãos (até 35° para cada lado), sempre preenchendo a tela.
/// Mão para o lado vira a imagem para o lado, para cima/baixo inclina, as duas mãos giram como um volante. Sem mãos na tela, volta devagar para o normal.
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

    // movimento de "câmera na mão" (como o celular segurado na mão): afasta no começo da gravação,
    // balança de leve durante e aproxima no fim
    private var introT: Double?, outroT: Double?, outroPending = false
    var handheld = true
    func beginIntro(_ t: Double) { lock.lock(); introT = t; outroT = nil; outroPending = false; lock.unlock() }
    func beginOutro() { lock.lock(); outroPending = true; lock.unlock() }
    func endPhases() { lock.lock(); introT = nil; outroT = nil; outroPending = false; lock.unlock() }

    func debugTarget(_ x: Double, _ y: Double) { lock.lock(); target = (x, y, 0, true); lastSeenT = 1e9; frameN = 1; lock.unlock() }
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
                prevHandX = h.x
            } else if t - lastSeenT > 0.6 { target = (0, 0, 0, false); prevHandX = nil }
        }
        // suavização (sem tremer) e volta inteira com atrito, parando certinho em 0°
        // sutil e lento: a imagem leva ~1,5 s para acompanhar a mão
        let k = 1 - exp(-dt * 1.4)
        x += (target.x - x) * k; y += (target.y - y) * k; roll += (target.roll - roll) * k
        spin += spinVel * dt
        spinVel *= exp(-dt * 1.6)
        if abs(spinVel) < 60 {
            let near = (spin / 360).rounded() * 360
            spin += (near - spin) * (1 - exp(-dt * 5)); spinVel = 0
        }
        zoom += ((target.seen ? 1.02 : 1.0) - zoom) * k

        // meia volta (180°): de −85° a +85°, a imagem nunca mostra o verso
        if outroPending { outroT = t; outroPending = false }
        var hz = 1.0, hYaw = 0.0, hPitch = 0.0, hRoll = 0.0
        if handheld {
            if let i0 = introT {
                let v = max(0, min(1, (t - i0) / 1.3)), q = 1 - pow(1 - v, 3)
                hz += 0.42 * (1 - q); hYaw += 14 * (1 - q); hRoll += -6 * (1 - q); hPitch += 6 * (1 - q)
                // balanço leve de quem segura o celular
                let w = t - i0
                hYaw += 1.4 * sin(w * 0.3) + 0.4 * sin(w * 0.8); hRoll += 0.6 * sin(w * 0.22 + 1); hz += 0.01 * sin(w * 0.4)
            }
            if let o0 = outroT {
                let v = max(0, min(1, (t - o0) / 1.15)), q = v * v * (3 - 2 * v)
                hz += 0.3 * q; hYaw += -10 * q; hRoll += 4 * q; hPitch += -7 * q
            }
        }
        // o quadro sempre preenche a tela (sem cantos aparecendo): o giro fica até 35° para cada lado,
        // porque mais que isso exigiria aproximar 2 a 5 vezes e cortaria você
        let yaw = (max(-12, min(12, x * 12)) * intensity + hYaw) * .pi / 180
        let pitch = (max(-5, min(5, -y * 5)) * intensity + hPitch) * .pi / 180
        let rollA = max(-0.06, min(0.06, roll * 0.1)) * intensity + x * 0.012 + hRoll * .pi / 180
        if abs(yaw) < 0.002 && abs(pitch) < 0.002 && abs(rollA) < 0.002 && abs(zoom - 1) < 0.002 && abs(hz - 1) < 0.002 { return img }

        // cantos do quadro girados em 3D e projetados (perspectiva)
        let W = e.width, H = e.height, f = Double(max(W, H)) * 1.5
        let sc = 1.0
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
        var q = [proj(-hw, hh), proj(hw, hh), proj(hw, -hh), proj(-hw, -hh)]
        // aproximação mínima para a tela ficar inteira dentro do quadro girado
        let c = CGPoint(x: e.midX, y: e.midY)
        var kz = 1.0
        let corners = [(-hw, hh), (hw, hh), (hw, -hh), (-hw, -hh)]
        for i in 0..<4 {
            let a = (Double(q[i].x - c.x), Double(q[i].y - c.y)), b = (Double(q[(i + 1) % 4].x - c.x), Double(q[(i + 1) % 4].y - c.y))
            let ed = (b.0 - a.0, b.1 - a.1)
            let C = ed.0 * a.1 - ed.1 * a.0
            guard abs(C) > 1e-6 else { continue }
            let sg: Double = C > 0 ? -1 : 1
            for p in corners { kz = max(kz, -sg * (ed.0 * p.1 - ed.1 * p.0) / abs(C)) }
        }
        kz = min(kz, 2.2) * 1.01 * zoom * hz
        q = q.map { CGPoint(x: c.x + ($0.x - c.x) * CGFloat(kz), y: c.y + ($0.y - c.y) * CGFloat(kz)) }
        let card = img.applyingFilter("CIPerspectiveTransform", parameters: [
            "inputTopLeft": CIVector(cgPoint: q[0]), "inputTopRight": CIVector(cgPoint: q[1]),
            "inputBottomRight": CIVector(cgPoint: q[2]), "inputBottomLeft": CIVector(cgPoint: q[3]),
        ])
        return card.composited(over: img).cropped(to: e)
    }
}
