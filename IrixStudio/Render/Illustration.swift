import UIKit

/// Ilustrações animadas em tela cheia (fundo escuro, traço branco e a cor de destaque), no estilo de vídeo explicativo.
/// Coordenadas do UIKit (topo = 0). A legenda continua por cima, embaixo.
enum Illustration {
    static let bg = UIColor(red: 0.035, green: 0.035, blue: 0.05, alpha: 1)

    static func ease(_ x: Double) -> CGFloat { let v = max(0, min(1, x)); return CGFloat(1 - pow(1 - v, 3)) }
    static func smooth(_ x: Double) -> CGFloat { let v = max(0, min(1, x)); return CGFloat(v * v * (3 - 2 * v)) }

    static func draw(_ scene: String, _ g: CGContext, W: CGFloat, H: CGFloat, u: Double, dur: Double, col: UIColor) {
        let lw = W * 0.009
        let white = UIColor(white: 0.93, alpha: 1)
        g.setLineCap(.round); g.setLineJoin(.round)
        func fillBg(_ c: UIColor = bg) { c.setFill(); g.fill(CGRect(x: 0, y: 0, width: W, height: H)) }
        func stroke(_ p: UIBezierPath, _ c: UIColor, _ w: CGFloat = lw) { c.setStroke(); p.lineWidth = w; p.lineCapStyle = .round; p.lineJoinStyle = .round; p.stroke() }
        func dot(_ p: CGPoint, _ r: CGFloat) {
            col.withAlphaComponent(0.25).setFill(); UIBezierPath(ovalIn: CGRect(x: p.x - r * 2, y: p.y - r * 2, width: r * 4, height: r * 4)).fill()
            white.setFill(); UIBezierPath(ovalIn: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2)).fill()
            col.setFill(); UIBezierPath(ovalIn: CGRect(x: p.x - r * 0.55, y: p.y - r * 0.55, width: r * 1.1, height: r * 1.1)).fill()
        }
        func glow(_ c: CGPoint, _ r: CGFloat, _ color: UIColor, _ a: CGFloat) {
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let gr = CGGradient(colorsSpace: cs, colors: [color.withAlphaComponent(a).cgColor, color.withAlphaComponent(0).cgColor] as CFArray, locations: [0, 1]) else { return }
            g.drawRadialGradient(gr, startCenter: c, startRadius: 0, endCenter: c, endRadius: r, options: [])
        }
        func vgrad(_ top: UIColor, _ bottom: UIColor, _ y0: CGFloat, _ y1: CGFloat) {
            let cs = CGColorSpaceCreateDeviceRGB()
            guard let gr = CGGradient(colorsSpace: cs, colors: [top.cgColor, bottom.cgColor] as CFArray, locations: [0, 1]) else { return }
            g.saveGState(); g.clip(to: CGRect(x: 0, y: y0, width: W, height: y1 - y0))
            g.drawLinearGradient(gr, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
            g.restoreGState()
        }
        /// caminho desenhado aos poucos: devolve o ponto da ponta
        func partial(_ pts: [CGPoint], _ k: CGFloat, _ c: UIColor, _ w: CGFloat = lw) -> CGPoint? {
            guard pts.count > 1, k > 0 else { return nil }
            let n = max(2, Int(CGFloat(pts.count - 1) * min(1, k)) + 1)
            let p = UIBezierPath(); p.move(to: pts[0]); for q in pts[1..<n] { p.addLine(to: q) }
            stroke(p, c, w)
            return pts[n - 1]
        }
        let cx = W / 2, cy = H * 0.4

        switch scene {
        case "grafico":
            fillBg()
            for i in 0..<5 { let y = H * (0.26 + 0.075 * CGFloat(i)); let p = UIBezierPath(); p.move(to: CGPoint(x: W * 0.12, y: y)); p.addLine(to: CGPoint(x: W * 0.88, y: y)); stroke(p, white.withAlphaComponent(0.1), 2) }
            let pts = (0...120).map { i -> CGPoint in let x = Double(i) / 120; return CGPoint(x: W * (0.12 + 0.76 * CGFloat(x)), y: cy - H * 0.13 * CGFloat(sin(x * .pi * 2.2 + 0.4))) }
            if let tip = partial(pts, ease(u / 1.4), col, lw * 1.2) { dot(tip, W * 0.016) }

        case "linha":
            fillBg()
            let a = CGPoint(x: W * 0.12, y: H * 0.56), b = CGPoint(x: W * 0.88, y: H * 0.26)
            let dash = UIBezierPath(); dash.move(to: a); dash.addLine(to: b); dash.setLineDash([W * 0.02, W * 0.02], count: 2, phase: 0)
            stroke(dash, white.withAlphaComponent(0.55), lw * 0.6)
            let pts = (0...140).map { i -> CGPoint in
                let x = Double(i) / 140
                let base = CGPoint(x: a.x + (b.x - a.x) * CGFloat(x), y: a.y + (b.y - a.y) * CGFloat(x))
                return CGPoint(x: base.x, y: base.y - H * 0.09 * CGFloat(sin(x * .pi * 3)) * CGFloat(1 - x * 0.3))
            }
            if let tip = partial(pts, ease(u / 1.6), col, lw * 1.2) { dot(tip, W * 0.016) }

        case "janela":
            fillBg()
            for (k, x0) in [W * 0.16, W * 0.54].enumerated() {
                let r = CGRect(x: x0, y: H * 0.22, width: W * 0.3, height: H * 0.34)
                (k == 0 ? UIColor(white: 0.18, alpha: 1) : UIColor(white: 0.1, alpha: 1)).setFill(); UIBezierPath(rect: r).fill()
                let slats = 9
                let shown = Int(ease((u - Double(k) * 0.35) / 1.1) * CGFloat(slats) + 0.5)
                for s in 0..<shown {
                    let sr = CGRect(x: r.minX + W * 0.012, y: r.minY + CGFloat(s) * r.height / CGFloat(slats) + 3, width: r.width - W * 0.024, height: r.height / CGFloat(slats) - 6)
                    UIColor(white: k == 0 ? 0.62 : 0.3, alpha: 1).setFill(); UIBezierPath(rect: sr).fill()
                }
                stroke(UIBezierPath(rect: r), white.withAlphaComponent(0.35), 3)
            }

        case "por_do_sol":
            let horizon = H * 0.6
            vgrad(UIColor(red: 0.1, green: 0.12, blue: 0.22, alpha: 1), UIColor(red: 0.98, green: 0.62, blue: 0.3, alpha: 1), 0, horizon)
            let sy = horizon - H * 0.12 + H * 0.12 * ease(u / max(1.5, dur))
            glow(CGPoint(x: cx, y: sy), W * 0.42, UIColor(red: 1, green: 0.75, blue: 0.4, alpha: 1), 0.9)
            UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1).setFill(); UIBezierPath(ovalIn: CGRect(x: cx - W * 0.09, y: sy - W * 0.09, width: W * 0.18, height: W * 0.18)).fill()
            UIColor(red: 0.05, green: 0.05, blue: 0.08, alpha: 1).setFill(); g.fill(CGRect(x: 0, y: horizon, width: W, height: H - horizon))

        case "sol":
            vgrad(UIColor(red: 0.45, green: 0.65, blue: 0.9, alpha: 1), UIColor(red: 0.98, green: 0.92, blue: 0.78, alpha: 1), 0, H)
            let c = CGPoint(x: cx, y: cy)
            glow(c, W * 0.45, UIColor(red: 1, green: 0.95, blue: 0.7, alpha: 1), 0.9)
            let rot = CGFloat(u * 0.5)
            let pulse = 1 + 0.08 * CGFloat(sin(u * 4))
            for i in 0..<12 {
                let ang = rot + CGFloat(i) * .pi / 6
                let r0 = W * 0.17, r1 = W * (0.23 + (i % 2 == 0 ? 0.05 : 0.02)) * pulse
                let p = UIBezierPath(); p.move(to: CGPoint(x: c.x + cos(ang) * r0, y: c.y + sin(ang) * r0)); p.addLine(to: CGPoint(x: c.x + cos(ang) * r1, y: c.y + sin(ang) * r1))
                stroke(p, UIColor(red: 1, green: 0.8, blue: 0.3, alpha: ease(u / 0.6)), lw * 0.8)
            }
            UIColor(red: 1, green: 0.85, blue: 0.45, alpha: 1).setFill(); UIBezierPath(ovalIn: CGRect(x: c.x - W * 0.13, y: c.y - W * 0.13, width: W * 0.26, height: W * 0.26)).fill()

        case "lampada":
            fillBg()
            let on = ease(u / 0.8) * (0.85 + 0.15 * CGFloat(sin(u * 5)))
            let shadeTop = H * 0.3
            glow(CGPoint(x: cx, y: shadeTop + H * 0.08), W * 0.55 * on + 1, UIColor(red: 1, green: 0.85, blue: 0.55, alpha: 1), 0.55 * on)
            let shade = UIBezierPath()
            shade.move(to: CGPoint(x: cx - W * 0.09, y: shadeTop)); shade.addLine(to: CGPoint(x: cx + W * 0.09, y: shadeTop))
            shade.addLine(to: CGPoint(x: cx + W * 0.15, y: shadeTop + H * 0.075)); shade.addLine(to: CGPoint(x: cx - W * 0.15, y: shadeTop + H * 0.075)); shade.close()
            UIColor(red: 0.97, green: 0.9, blue: 0.76, alpha: 1).setFill(); shade.fill()
            let pole = UIBezierPath(); pole.move(to: CGPoint(x: cx, y: shadeTop + H * 0.075)); pole.addLine(to: CGPoint(x: cx, y: H * 0.56))
            pole.move(to: CGPoint(x: cx - W * 0.08, y: H * 0.56)); pole.addLine(to: CGPoint(x: cx + W * 0.08, y: H * 0.56))
            stroke(pole, UIColor(red: 0.97, green: 0.9, blue: 0.76, alpha: 1), lw * 0.7)

        case "celular":
            fillBg()
            let r = CGRect(x: cx - W * 0.19, y: H * 0.17, width: W * 0.38, height: H * 0.42)
            stroke(UIBezierPath(roundedRect: r, cornerRadius: W * 0.05), white, lw * 0.8)
            let notch = UIBezierPath(); notch.move(to: CGPoint(x: cx - W * 0.04, y: r.minY + W * 0.035)); notch.addLine(to: CGPoint(x: cx + W * 0.04, y: r.minY + W * 0.035)); stroke(notch, white, lw * 0.6)
            let cc = CGPoint(x: cx, y: r.minY + r.height * 0.33), cr = W * 0.11
            stroke(UIBezierPath(ovalIn: CGRect(x: cc.x - cr, y: cc.y - cr, width: cr * 2, height: cr * 2)), white, lw * 0.7)
            for i in 0..<12 { let a = CGFloat(i) * .pi / 6; let p = UIBezierPath(); p.move(to: CGPoint(x: cc.x + cos(a) * cr * 0.84, y: cc.y + sin(a) * cr * 0.84)); p.addLine(to: CGPoint(x: cc.x + cos(a) * cr * 0.93, y: cc.y + sin(a) * cr * 0.93)); stroke(p, white, 3) }
            let mAng = CGFloat(u * 2.4) - .pi / 2, hAng = CGFloat(u * 0.2) + .pi / 6
            let mh = UIBezierPath(); mh.move(to: cc); mh.addLine(to: CGPoint(x: cc.x + cos(mAng) * cr * 0.75, y: cc.y + sin(mAng) * cr * 0.75)); stroke(mh, white, lw * 0.6)
            let hh = UIBezierPath(); hh.move(to: cc); hh.addLine(to: CGPoint(x: cc.x + cos(hAng) * cr * 0.5, y: cc.y + sin(hAng) * cr * 0.5)); stroke(hh, col, lw * 0.9)
            for i in 0..<3 {
                let y = r.minY + r.height * (0.66 + 0.1 * CGFloat(i))
                let done = u > 0.5 + Double(i) * 0.45
                let ic = CGRect(x: r.minX + W * 0.06, y: y - W * 0.022, width: W * 0.044, height: W * 0.044)
                stroke(UIBezierPath(ovalIn: ic), col, lw * 0.5)
                if done {
                    let ck = UIBezierPath(); ck.move(to: CGPoint(x: ic.minX + ic.width * 0.25, y: ic.midY)); ck.addLine(to: CGPoint(x: ic.midX - 2, y: ic.maxY - ic.height * 0.28)); ck.addLine(to: CGPoint(x: ic.maxX - ic.width * 0.2, y: ic.minY + ic.height * 0.28))
                    col.setFill(); UIBezierPath(ovalIn: ic).fill(); stroke(ck, bg, lw * 0.45)
                }
                let ln = UIBezierPath(); ln.move(to: CGPoint(x: ic.maxX + W * 0.03, y: y)); ln.addLine(to: CGPoint(x: r.maxX - W * 0.08, y: y)); stroke(ln, white.withAlphaComponent(0.6), lw * 0.5)
            }
            if u > 1.3 {
                let k = CGFloat(sin((u - 1.3) * 18)) * 0.5 + 0.5
                for j in 0..<2 {
                    let rr = W * (0.24 + 0.04 * CGFloat(j))
                    let arc = UIBezierPath(arcCenter: CGPoint(x: cx, y: r.minY + W * 0.02), radius: rr, startAngle: -.pi * 0.78, endAngle: -.pi * 0.22, clockwise: true)
                    stroke(arc, col.withAlphaComponent(0.4 + 0.6 * k), lw * 0.7)
                }
            }

        case "olho":
            fillBg()
            let blink = u > 1.1 && u < 1.35 ? CGFloat(1 - abs((u - 1.225) / 0.125)) : 0
            let open = max(0.05, 1 - blink) * ease(u / 0.5)
            let ew = W * 0.62, eh = W * 0.3 * open
            let eye = UIBezierPath()
            eye.move(to: CGPoint(x: cx - ew / 2, y: cy)); eye.addQuadCurve(to: CGPoint(x: cx + ew / 2, y: cy), controlPoint: CGPoint(x: cx, y: cy - eh))
            eye.addQuadCurve(to: CGPoint(x: cx - ew / 2, y: cy), controlPoint: CGPoint(x: cx, y: cy + eh))
            g.saveGState(); eye.addClip()
            let lookX = W * 0.05 * CGFloat(sin(u * 1.5))
            col.setFill(); UIBezierPath(ovalIn: CGRect(x: cx + lookX - W * 0.1, y: cy - W * 0.1, width: W * 0.2, height: W * 0.2)).fill()
            bg.setFill(); UIBezierPath(ovalIn: CGRect(x: cx + lookX - W * 0.045, y: cy - W * 0.045, width: W * 0.09, height: W * 0.09)).fill()
            white.setFill(); UIBezierPath(ovalIn: CGRect(x: cx + lookX + W * 0.02, y: cy - W * 0.05, width: W * 0.03, height: W * 0.03)).fill()
            g.restoreGState()
            stroke(eye, white, lw)

        case "lua":
            fillBg(UIColor(red: 0.03, green: 0.04, blue: 0.09, alpha: 1))
            for i in 0..<18 { let x = W * CGFloat((i * 37) % 100) / 100, y = H * CGFloat((i * 53) % 60) / 100; white.withAlphaComponent(0.2 + 0.3 * CGFloat(abs(sin(u * 2 + Double(i))))).setFill(); UIBezierPath(ovalIn: CGRect(x: x, y: y, width: 5, height: 5)).fill() }
            let mc = CGPoint(x: cx - W * 0.05, y: cy)
            glow(mc, W * 0.35, col, 0.25)
            // lua crescente: o círculo menos um círculo deslocado (sem tampar o brilho)
            g.saveGState()
            let cut = UIBezierPath(rect: CGRect(x: 0, y: 0, width: W, height: H)); cut.append(UIBezierPath(ovalIn: CGRect(x: mc.x - W * 0.07, y: mc.y - W * 0.19, width: W * 0.28, height: W * 0.28)))
            cut.usesEvenOddFillRule = true; cut.addClip()
            col.setFill(); UIBezierPath(ovalIn: CGRect(x: mc.x - W * 0.14, y: mc.y - W * 0.14, width: W * 0.28, height: W * 0.28)).fill()
            g.restoreGState()
            for k in 0..<3 {
                let t = (u - Double(k) * 0.45).truncatingRemainder(dividingBy: 1.5)
                guard u - Double(k) * 0.45 > 0 else { continue }
                let a = CGFloat(1 - t / 1.5)
                let f = UIFont.systemFont(ofSize: W * (0.05 + 0.015 * CGFloat(k)), weight: .heavy)
                NSAttributedString(string: "z", attributes: [.font: f, .foregroundColor: white.withAlphaComponent(a)]).draw(at: CGPoint(x: cx + W * (0.12 + 0.05 * CGFloat(k)), y: cy - W * 0.1 - CGFloat(t) * H * 0.08 - CGFloat(k) * W * 0.04))
            }

        case "haltere":
            fillBg()
            let lift = CGFloat(sin(u * 3.2)) * H * 0.05
            let y = cy + lift
            let bar = UIBezierPath(); bar.move(to: CGPoint(x: cx - W * 0.25, y: y)); bar.addLine(to: CGPoint(x: cx + W * 0.25, y: y)); stroke(bar, white, lw * 1.2)
            for s in [-1.0, 1.0] as [CGFloat] {
                for (j, h) in [W * 0.22, W * 0.17].enumerated() {
                    let x = cx + s * (W * 0.2 + CGFloat(j) * W * 0.05)
                    let pr = CGRect(x: x - W * 0.022, y: y - h / 2, width: W * 0.044, height: h)
                    (j == 0 ? col : white).setFill(); UIBezierPath(roundedRect: pr, cornerRadius: W * 0.01).fill()
                }
            }
            for k in 0..<3 { let p = UIBezierPath(); let x = cx - W * 0.08 + CGFloat(k) * W * 0.08; p.move(to: CGPoint(x: x, y: y + H * 0.1)); p.addLine(to: CGPoint(x: x, y: y + H * 0.13 + lift * 0.3)); stroke(p, col.withAlphaComponent(0.5), lw * 0.5) }

        case "agua":
            fillBg()
            let gr = CGRect(x: cx - W * 0.13, y: H * 0.24, width: W * 0.26, height: H * 0.3)
            let glass = UIBezierPath(); glass.move(to: CGPoint(x: gr.minX, y: gr.minY)); glass.addLine(to: CGPoint(x: gr.minX + W * 0.025, y: gr.maxY)); glass.addLine(to: CGPoint(x: gr.maxX - W * 0.025, y: gr.maxY)); glass.addLine(to: CGPoint(x: gr.maxX, y: gr.minY))
            let level = gr.maxY - gr.height * 0.85 * ease(u / 1.6)
            g.saveGState(); let clipP = UIBezierPath(cgPath: glass.cgPath); clipP.close(); clipP.addClip()
            let wave = UIBezierPath(); wave.move(to: CGPoint(x: gr.minX - 10, y: gr.maxY + 10))
            for i in 0...40 { let x = gr.minX - 10 + (gr.width + 20) * CGFloat(i) / 40; wave.addLine(to: CGPoint(x: x, y: level + 8 * CGFloat(sin(Double(i) / 4 + u * 6)))) }
            wave.addLine(to: CGPoint(x: gr.maxX + 10, y: gr.maxY + 10)); wave.close()
            UIColor(red: 0.35, green: 0.7, blue: 1, alpha: 0.85).setFill(); wave.fill()
            g.restoreGState()
            stroke(glass, white, lw)

        case "calendario":
            fillBg()
            let r = CGRect(x: cx - W * 0.3, y: H * 0.2, width: W * 0.6, height: W * 0.6)
            stroke(UIBezierPath(roundedRect: r, cornerRadius: W * 0.03), white, lw * 0.8)
            col.setFill(); UIBezierPath(roundedRect: CGRect(x: r.minX, y: r.minY, width: r.width, height: W * 0.1), byRoundingCorners: [.topLeft, .topRight], cornerRadii: CGSize(width: W * 0.03, height: W * 0.03)).fill()
            let n = Int(ease(u / 1.6) * 12)
            for i in 0..<20 {
                let cxi = r.minX + W * 0.06 + CGFloat(i % 5) * W * 0.12, cyi = r.minY + W * 0.17 + CGFloat(i / 5) * W * 0.11
                if i < n { col.setFill(); UIBezierPath(ovalIn: CGRect(x: cxi - W * 0.025, y: cyi - W * 0.025, width: W * 0.05, height: W * 0.05)).fill() }
                else { white.withAlphaComponent(0.25).setFill(); UIBezierPath(ovalIn: CGRect(x: cxi - 6, y: cyi - 6, width: 12, height: 12)).fill() }
            }

        case "coracao":
            fillBg()
            let beat = 1 + 0.1 * CGFloat(max(0, sin(u * 7)))
            let s = W * 0.2 * beat
            let h = UIBezierPath()
            h.move(to: CGPoint(x: cx, y: cy + s * 0.9))
            h.addCurve(to: CGPoint(x: cx - s, y: cy - s * 0.2), controlPoint1: CGPoint(x: cx - s * 0.2, y: cy + s * 0.55), controlPoint2: CGPoint(x: cx - s, y: cy + s * 0.25))
            h.addArc(withCenter: CGPoint(x: cx - s * 0.5, y: cy - s * 0.2), radius: s * 0.5, startAngle: .pi, endAngle: 0, clockwise: true)
            h.addArc(withCenter: CGPoint(x: cx + s * 0.5, y: cy - s * 0.2), radius: s * 0.5, startAngle: .pi, endAngle: 0, clockwise: true)
            h.addCurve(to: CGPoint(x: cx, y: cy + s * 0.9), controlPoint1: CGPoint(x: cx + s, y: cy + s * 0.25), controlPoint2: CGPoint(x: cx + s * 0.2, y: cy + s * 0.55))
            glow(CGPoint(x: cx, y: cy), W * 0.4, col, 0.3); col.setFill(); h.fill()
            let ys = H * 0.58
            let pts = (0...100).map { i -> CGPoint in let x = CGFloat(i) / 100; let spike: CGFloat = abs(x - 0.5) < 0.04 ? -H * 0.06 * (1 - abs(x - 0.5) / 0.04) : 0; return CGPoint(x: W * (0.12 + 0.76 * x), y: ys + spike) }
            _ = partial(pts, ease(u / 1.2), white, lw * 0.6)

        case "alerta":
            fillBg()
            let s = W * 0.32
            let tri = [CGPoint(x: cx, y: cy - s * 0.95), CGPoint(x: cx + s, y: cy + s * 0.75), CGPoint(x: cx - s, y: cy + s * 0.75), CGPoint(x: cx, y: cy - s * 0.95)]
            var pts: [CGPoint] = []
            for i in 0..<3 { for k in 0...30 { let t = CGFloat(k) / 30; pts.append(CGPoint(x: tri[i].x + (tri[i + 1].x - tri[i].x) * t, y: tri[i].y + (tri[i + 1].y - tri[i].y) * t)) } }
            _ = partial(pts, ease(u / 0.9), col, lw * 1.3)
            if u > 0.8 {
                let a = ease((u - 0.8) / 0.3)
                let ex = UIBezierPath(); ex.move(to: CGPoint(x: cx, y: cy - s * 0.35)); ex.addLine(to: CGPoint(x: cx, y: cy + s * 0.25)); stroke(ex, white.withAlphaComponent(a), lw * 1.4)
                white.withAlphaComponent(a).setFill(); UIBezierPath(ovalIn: CGRect(x: cx - lw, y: cy + s * 0.45, width: lw * 2, height: lw * 2)).fill()
            }

        case "check":
            fillBg()
            let r = W * 0.22
            let circ = (0...80).map { i -> CGPoint in let a = -CGFloat.pi / 2 + 2 * .pi * CGFloat(i) / 80; return CGPoint(x: cx + cos(a) * r, y: cy + sin(a) * r) }
            _ = partial(circ, ease(u / 0.8), col, lw * 1.2)
            if u > 0.7 {
                let ck = [CGPoint(x: cx - r * 0.45, y: cy + r * 0.02), CGPoint(x: cx - r * 0.1, y: cy + r * 0.35), CGPoint(x: cx + r * 0.5, y: cy - r * 0.3)]
                var pts: [CGPoint] = []
                for i in 0..<2 { for k in 0...20 { let t = CGFloat(k) / 20; pts.append(CGPoint(x: ck[i].x + (ck[i + 1].x - ck[i].x) * t, y: ck[i].y + (ck[i + 1].y - ck[i].y) * t)) } }
                _ = partial(pts, ease((u - 0.7) / 0.4), white, lw * 1.4)
            }

        case "crescimento":
            fillBg()
            let base = H * 0.56
            for i in 0..<4 {
                let h = H * (0.08 + 0.07 * CGFloat(i)) * ease((u - Double(i) * 0.18) / 0.6)
                let r = CGRect(x: W * (0.2 + 0.16 * CGFloat(i)), y: base - h, width: W * 0.1, height: h)
                (i == 3 ? col : white.withAlphaComponent(0.8)).setFill(); UIBezierPath(roundedRect: r, cornerRadius: W * 0.012).fill()
            }
            let pts = (0...60).map { i -> CGPoint in let x = CGFloat(i) / 60; return CGPoint(x: W * (0.16 + 0.68 * x), y: base - H * 0.04 - H * 0.28 * x * x) }
            if let tip = partial(pts, ease((u - 0.6) / 0.8), col, lw) { dot(tip, W * 0.014) }
            let ax = UIBezierPath(); ax.move(to: CGPoint(x: W * 0.14, y: base)); ax.addLine(to: CGPoint(x: W * 0.86, y: base)); stroke(ax, white.withAlphaComponent(0.4), 3)

        default:
            fillBg()
        }
    }
}
