import CoreImage
import UIKit

/// Elementos soltos sobre o vídeo: antes e depois (quadros reais), frase riscada, ícones em fila com notificação,
/// ícones proibidos, botão "Saiba mais" com cursor e seta à mão, etiqueta de preço, selo, objeto sobre a cabeça e círculo desenhado.
final class OverlayRenderer {
    static let kinds: Set<String> = ["antes_depois", "riscado", "apps", "proibido", "cta", "preco", "selo", "objeto", "circulo"]

    struct Img { var img: CIImage; var size: CGSize }
    struct Part { var img: Img; var center: CGPoint; var appear: Double; var anim: String; var dur: Double = 0.35; var vanish: Double = .infinity; var rot: CGFloat = 0 }
    struct Built {
        var card: MotionCard
        var parts: [Part] = []
        var before: CGRect? = nil, after: CGRect? = nil       // miniaturas ao vivo (CI)
        var beforeFrame: Img? = nil, afterFrame: Img? = nil
        var strike: (CGRect, Double)? = nil
        var cursor: Img? = nil; var cursorTo: CGPoint = .zero; var clickAt: Double = 0
        var pressed: Img? = nil; var buttonCenter: CGPoint = .zero
        var ring: [Img] = []; var ringCenter: CGPoint = .zero
    }
    private var built: [Built] = []
    let W: CGFloat, H: CGFloat
    let baseAccent: UIColor
    private(set) var accent: UIColor
    private let frame: CGRect
    private let clear: CIImage
    static let yellow = UIColor(red: 1, green: 0.86, blue: 0.1, alpha: 1)

    init(_ tl: Timeline) {
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        frame = CGRect(x: 0, y: 0, width: W, height: H)
        clear = CIImage(color: .clear).cropped(to: frame)
        baseAccent = CaptionRenderer.color(hex: tl.cardColor ?? MotionCards.defaultColor) ?? .orange
        accent = baseAccent
        for c in tl.cards ?? [] where Self.kinds.contains(c.kind) { built.append(build(c)) }
    }
    var isEmpty: Bool { built.isEmpty }
    func active(_ t: Double) -> Bool { built.contains { t >= $0.card.start && t < $0.card.end } }

    static func ease(_ x: Double) -> Double { let v = max(0, min(1, x)); return 1 - pow(1 - v, 3) }
    static func back(_ x: Double) -> Double { let v = max(0, min(1, x)); let c1 = 1.70158, c3 = c1 + 1; return 1 + c3 * pow(v - 1, 3) + c1 * pow(v - 1, 2) }
    private func a(_ i: CIImage, _ v: Double) -> CIImage { CardRenderer.alpha(i, v) }
    /// ponto em frações (de cima para baixo) → Core Image
    private func P(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x * W, y: H - y * H) }
    private func draw(_ size: CGSize, _ f: (CGContext, CGSize) -> Void) -> Img {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let s = CGSize(width: max(1, ceil(size.width)), height: max(1, ceil(size.height)))
        let ui = UIGraphicsImageRenderer(size: s, format: fmt).image { f($0.cgContext, s) }
        return Img(img: ui.cgImage.map { CIImage(cgImage: $0) } ?? clear, size: s)
    }
    private func sym(_ n: String, _ s: CGFloat, _ c: UIColor) -> UIImage? {
        (UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: s, weight: .bold)) ?? UIImage(systemName: "sparkles"))?.withTintColor(c, renderingMode: .alwaysOriginal)
    }
    private func place(_ i: Img, _ c: CGPoint, scale s: CGFloat = 1, rot: CGFloat = 0) -> CIImage {
        i.img.transformed(by: CGAffineTransform(translationX: -i.size.width / 2, y: -i.size.height / 2).concatenating(CGAffineTransform(rotationAngle: rot))
            .concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: c.x, y: c.y)))
    }
    private func label(_ t: String, font f: UIFont, fg: UIColor, bg: UIColor, pad: CGFloat = 14) -> Img {
        let sz = (t as NSString).size(withAttributes: [.font: f])
        return draw(CGSize(width: sz.width + pad * 2, height: f.lineHeight + pad)) { g, s in
            g.setFillColor(bg.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height * 0.22).cgPath); g.fillPath()
            (t as NSString).draw(at: CGPoint(x: pad, y: pad / 2), withAttributes: [.font: f, .foregroundColor: fg])
        }
    }
    private func outlined(_ t: String, font f: UIFont, color: UIColor = .white, maxW: CGFloat) -> Img {
        let para = NSMutableParagraphStyle(); para.alignment = .center
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .paragraphStyle: para]
        let br = (t as NSString).boundingRect(with: CGSize(width: maxW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
        return draw(CGSize(width: maxW + 20, height: br.height + 20)) { g, s in
            let r = CGRect(x: 10, y: 10, width: maxW, height: br.height)
            var a1 = attrs; a1[.strokeColor] = UIColor.black; a1[.strokeWidth] = 12.0; a1[.foregroundColor] = UIColor.black
            g.setShadow(offset: CGSize(width: 0, height: 3), blur: 6, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            (t as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: a1, context: nil)
            var a2 = attrs; a2[.foregroundColor] = color
            (t as NSString).draw(with: r, options: [.usesLineFragmentOrigin], attributes: a2, context: nil)
        }
    }
    /// ícone de app: imagem escolhida por você (caminho) ou ícone genérico colorido
    private func appIcon(_ name: String, size s: CGFloat, index k: Int) -> Img {
        let cols: [UIColor] = [UIColor(white: 0.08, alpha: 1), UIColor(red: 0.85, green: 0.45, blue: 0.3, alpha: 1), .white, UIColor(red: 0.1, green: 0.1, blue: 0.35, alpha: 1), UIColor(red: 0.2, green: 0.6, blue: 0.95, alpha: 1)]
        return draw(CGSize(width: s, height: s)) { g, sz in
            let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: sz).insetBy(dx: 3, dy: 3), cornerRadius: sz.width * 0.24)
            g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: 4), blur: 10, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            g.setFillColor(cols[k % cols.count].cgColor); g.addPath(p.cgPath); g.fillPath(); g.restoreGState()
            g.addPath(p.cgPath); g.clip()
            if name.hasPrefix("/"), let ui = UIImage(contentsOfFile: name) {
                ui.draw(in: CGRect(origin: .zero, size: sz))
            } else {
                let fg: UIColor = k % cols.count == 2 ? .black : .white
                let ic = MotionCards.iconFor(name) == "sparkles" ? ["bubble.left.and.text.bubble.right.fill", "wand.and.stars", "scissors", "film", "music.note"][k % 5] : MotionCards.iconFor(name)
                self.sym(ic, sz.width * 0.42, fg)?.draw(in: CGRect(origin: .zero, size: sz).insetBy(dx: sz.width * 0.24, dy: sz.width * 0.24))
            }
        }
    }

    // MARK: montagem

    private func build(_ c: MotionCard) -> Built {
        accent = c.color.flatMap { CaptionRenderer.color(hex: $0) } ?? baseAccent
        var b = Built(card: c)
        let y = Self.yellow
        switch c.kind {
        case "antes_depois":
            let tw = W * 0.3, th = tw * 16 / 9
            b.before = CGRect(x: W * 0.08, y: H - H * 0.075 - th, width: tw, height: th)
            b.after = CGRect(x: W * 0.62, y: H - H * 0.075 - th, width: tw, height: th)
            func border(_ col: UIColor, glow: Bool) -> Img {
                draw(CGSize(width: tw + 20, height: th + 20)) { g, s in
                    let p = UIBezierPath(roundedRect: CGRect(x: 10, y: 10, width: tw, height: th), cornerRadius: tw * 0.07)
                    if glow { g.setShadow(offset: .zero, blur: 14, color: col.cgColor) }
                    g.setStrokeColor(col.cgColor); g.setLineWidth(7); g.addPath(p.cgPath); g.strokePath()
                }
            }
            b.beforeFrame = border(.white, glow: false)
            b.afterFrame = border(y, glow: true)
            let f = UIFont.systemFont(ofSize: W * 0.032, weight: .black)
            b.parts.append(Part(img: label("ANTES", font: f, fg: .black, bg: .white), center: CGPoint(x: b.before!.midX, y: b.before!.maxY), appear: 0.15, anim: "pop"))
            b.parts.append(Part(img: label("DEPOIS", font: f, fg: .black, bg: y), center: CGPoint(x: b.after!.midX, y: b.after!.maxY), appear: 0.75, anim: "pop"))
            let arrow = draw(CGSize(width: W * 0.16, height: W * 0.08)) { g, s in
                g.setStrokeColor(UIColor.white.cgColor); g.setLineWidth(7); g.setLineCap(.round); g.setLineJoin(.round)
                g.move(to: CGPoint(x: 6, y: s.height / 2)); g.addLine(to: CGPoint(x: s.width - 8, y: s.height / 2))
                g.move(to: CGPoint(x: s.width - s.height * 0.45, y: s.height * 0.15)); g.addLine(to: CGPoint(x: s.width - 8, y: s.height / 2)); g.addLine(to: CGPoint(x: s.width - s.height * 0.45, y: s.height * 0.85))
                g.strokePath()
            }
            b.parts.append(Part(img: arrow, center: CGPoint(x: W * 0.5, y: b.before!.midY), appear: 0.45, anim: "grow", dur: 0.3))
            if !c.title.isEmpty {
                let t = outlined(c.title.uppercased(), font: CaptionRenderer.uiFont("Anton", size: W * 0.06), color: y, maxW: tw * 0.95)
                b.parts.append(Part(img: t, center: CGPoint(x: b.after!.midX, y: b.after!.minY + th * 0.3), appear: 1.0, anim: "pop"))
            }
        case "riscado":
            let t = c.title.isEmpty ? "não é isso" : c.title
            let im = outlined(t, font: UIFont.systemFont(ofSize: W * 0.058, weight: .heavy), maxW: W * 0.82)
            let ctr = P(0.5, 0.42)
            b.parts.append(Part(img: im, center: ctr, appear: 0.0, anim: "up"))
            let f = UIFont.systemFont(ofSize: W * 0.058, weight: .heavy)
            let tw = min(W * 0.82, (t as NSString).size(withAttributes: [.font: f]).width)
            b.strike = (CGRect(x: ctr.x - tw / 2 - 8, y: ctr.y - 4, width: tw + 16, height: 9), 0.45)
        case "apps", "proibido":
            let names = c.items.isEmpty ? ["App 1", "App 2", "App 3"] : Array(c.items.prefix(5))
            let s = W * 0.14, gap = W * 0.035
            let total = CGFloat(names.count) * s + CGFloat(names.count - 1) * gap
            for (k, n) in names.enumerated() {
                let cx = (W - total) / 2 + s / 2 + CGFloat(k) * (s + gap)
                let ctr = CGPoint(x: cx, y: H - H * 0.075 - s / 2)
                b.parts.append(Part(img: appIcon(n, size: s, index: k), center: ctr, appear: 0.1 + Double(k) * 0.28, anim: "pop", dur: 0.4))
                if c.kind == "apps" {
                    let badge = draw(CGSize(width: s * 0.36, height: s * 0.36)) { g, sz in
                        g.setFillColor(UIColor.systemRed.cgColor); g.fillEllipse(in: CGRect(origin: .zero, size: sz))
                        let f = UIFont.systemFont(ofSize: sz.width * 0.55, weight: .bold); let w = ("1" as NSString).size(withAttributes: [.font: f]).width
                        ("1" as NSString).draw(at: CGPoint(x: (sz.width - w) / 2, y: (sz.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.white])
                    }
                    b.parts.append(Part(img: badge, center: CGPoint(x: ctr.x + s * 0.42, y: ctr.y + s * 0.42), appear: 0.35 + Double(k) * 0.28, anim: "pop", dur: 0.25))
                } else {
                    let no = draw(CGSize(width: s * 1.05, height: s * 1.05)) { g, sz in
                        g.setStrokeColor(UIColor.systemRed.cgColor); g.setLineWidth(sz.width * 0.09)
                        g.strokeEllipse(in: CGRect(origin: .zero, size: sz).insetBy(dx: sz.width * 0.06, dy: sz.width * 0.06))
                        g.move(to: CGPoint(x: sz.width * 0.2, y: sz.height * 0.2)); g.addLine(to: CGPoint(x: sz.width * 0.8, y: sz.height * 0.8)); g.strokePath()
                    }
                    b.parts.append(Part(img: no, center: ctr, appear: 0.45 + Double(k) * 0.28, anim: "stamp", dur: 0.3))
                }
            }
        case "cta":
            let t = c.title.isEmpty ? "Saiba mais" : c.title
            let f = UIFont.systemFont(ofSize: W * 0.05, weight: .bold)
            let tw = (t as NSString).size(withAttributes: [.font: f]).width
            func button(_ bg: UIColor) -> Img {
                draw(CGSize(width: tw + W * 0.16, height: W * 0.13)) { g, s in
                    g.setShadow(offset: CGSize(width: 0, height: 5), blur: 12, color: UIColor.black.withAlphaComponent(0.45).cgColor)
                    g.setFillColor(bg.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 6, dy: 6), cornerRadius: s.height / 2).cgPath); g.fillPath()
                    g.setShadow(offset: .zero, blur: 0, color: nil)
                    (t as NSString).draw(at: CGPoint(x: W * 0.06, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.black])
                    self.sym("chevron.right", f.pointSize * 0.8, .black)?.draw(in: CGRect(x: s.width - W * 0.085, y: s.height / 2 - f.pointSize * 0.4, width: f.pointSize * 0.6, height: f.pointSize * 0.8))
                }
            }
            b.buttonCenter = P(0.5, 0.6)
            b.parts.append(Part(img: button(.white), center: b.buttonCenter, appear: 0.1, anim: "pop", dur: 0.4, vanish: 1.25))
            b.pressed = button(UIColor(white: 0.85, alpha: 1))
            b.clickAt = 1.25
            b.cursorTo = CGPoint(x: b.buttonCenter.x + tw * 0.25, y: b.buttonCenter.y - W * 0.02)
            b.cursor = draw(CGSize(width: W * 0.09, height: W * 0.09)) { g, s in
                g.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.cgColor)
                self.sym("cursorarrow", s.width * 0.8, .white)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.08, dy: s.width * 0.08))
            }
            let hand = c.sub.isEmpty ? "aqui" : c.sub
            let hf = UIFont(name: "MarkerFelt-Wide", size: W * 0.06) ?? UIFont.italicSystemFont(ofSize: W * 0.06)
            let hl = draw(CGSize(width: W * 0.5, height: W * 0.24)) { g, s in
                (hand as NSString).draw(at: CGPoint(x: s.width * 0.05, y: 0), withAttributes: [.font: hf, .foregroundColor: y])
                g.setStrokeColor(y.cgColor); g.setLineWidth(6); g.setLineCap(.round); g.setLineJoin(.round)
                let a0 = CGPoint(x: s.width * 0.42, y: hf.lineHeight * 0.6), a1 = CGPoint(x: s.width * 0.55, y: s.height - 10)
                g.move(to: a0); g.addQuadCurve(to: a1, control: CGPoint(x: s.width * 0.7, y: s.height * 0.35))
                g.move(to: CGPoint(x: a1.x - 24, y: a1.y - 14)); g.addLine(to: a1); g.addLine(to: CGPoint(x: a1.x + 8, y: a1.y - 26))
                g.strokePath()
            }
            b.parts.append(Part(img: hl, center: CGPoint(x: b.buttonCenter.x - W * 0.08, y: b.buttonCenter.y + W * 0.17), appear: 0.4, anim: "wipe", dur: 0.6))
        case "preco":
            let t = c.title.isEmpty ? "R$ 37" : c.title
            let f = CaptionRenderer.uiFont("Anton", size: W * 0.085)
            let tw = (t as NSString).size(withAttributes: [.font: f]).width
            let tag = draw(CGSize(width: tw + W * 0.17, height: W * 0.17)) { g, s in
                let notch = s.height * 0.38
                let path = UIBezierPath()
                path.move(to: CGPoint(x: notch, y: 4)); path.addLine(to: CGPoint(x: s.width - 10, y: 4)); path.addLine(to: CGPoint(x: s.width - 10, y: s.height - 4))
                path.addLine(to: CGPoint(x: notch, y: s.height - 4)); path.addLine(to: CGPoint(x: 6, y: s.height / 2)); path.close()
                g.setShadow(offset: CGSize(width: 0, height: 5), blur: 12, color: UIColor.black.withAlphaComponent(0.5).cgColor)
                g.setFillColor(y.cgColor); g.addPath(path.cgPath); g.fillPath()
                g.setShadow(offset: .zero, blur: 0, color: nil)
                g.setFillColor(UIColor(white: 0.1, alpha: 1).cgColor); g.fillEllipse(in: CGRect(x: notch * 0.55, y: s.height / 2 - 8, width: 16, height: 16))
                (t as NSString).draw(at: CGPoint(x: notch + W * 0.025, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.black])
            }
            b.parts.append(Part(img: tag, center: P(0.68, 0.16), appear: 0.1, anim: "swing", dur: 1.2, rot: -0.14))
            if !c.sub.isEmpty {
                let old = draw(CGSize(width: W * 0.4, height: W * 0.07)) { g, s in
                    let ff = UIFont.systemFont(ofSize: W * 0.04, weight: .bold)
                    (c.sub as NSString).draw(at: CGPoint(x: 4, y: 0), withAttributes: [.font: ff, .foregroundColor: UIColor.white, .strikethroughStyle: NSUnderlineStyle.thick.rawValue, .strikethroughColor: UIColor.systemRed])
                }
                b.parts.append(Part(img: old, center: P(0.72, 0.245), appear: 0.5, anim: "up"))
            }
        case "selo":
            let t = c.title.isEmpty ? "30" : c.title
            let d = W * 0.27
            let seal = draw(CGSize(width: d, height: d)) { g, s in
                let n = 18, rO = s.width / 2 - 4, rI = rO * 0.86
                let path = UIBezierPath()
                for k in 0..<(n * 2) {
                    let ang = CGFloat(k) * .pi / CGFloat(n), r = k % 2 == 0 ? rO : rI
                    let p = CGPoint(x: s.width / 2 + r * cos(ang), y: s.height / 2 + r * sin(ang))
                    k == 0 ? path.move(to: p) : path.addLine(to: p)
                }
                path.close()
                g.setShadow(offset: CGSize(width: 0, height: 5), blur: 12, color: UIColor.black.withAlphaComponent(0.5).cgColor)
                g.setFillColor(y.cgColor); g.addPath(path.cgPath); g.fillPath()
                g.setShadow(offset: .zero, blur: 0, color: nil)
                g.setStrokeColor(UIColor.black.withAlphaComponent(0.8).cgColor); g.setLineWidth(3); g.strokeEllipse(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.18, dy: s.width * 0.18))
                let f = CaptionRenderer.uiFont("Anton", size: s.width * (t.count > 3 ? 0.22 : 0.32))
                let w = (t as NSString).size(withAttributes: [.font: f]).width
                (t as NSString).draw(at: CGPoint(x: (s.width - w) / 2, y: s.height * 0.5 - f.lineHeight * (c.sub.isEmpty ? 0.5 : 0.62)), withAttributes: [.font: f, .foregroundColor: UIColor.black])
                if !c.sub.isEmpty {
                    let sf = UIFont.systemFont(ofSize: s.width * 0.08, weight: .heavy)
                    let sw = (c.sub.uppercased() as NSString).size(withAttributes: [.font: sf]).width
                    (c.sub.uppercased() as NSString).draw(at: CGPoint(x: (s.width - sw) / 2, y: s.height * 0.62), withAttributes: [.font: sf, .foregroundColor: UIColor.black])
                }
            }
            b.parts.append(Part(img: seal, center: P(0.22, 0.17), appear: 0.1, anim: "spin", dur: 0.6))
        case "objeto":
            let s = W * 0.26
            let ic = c.icon.isEmpty ? "wallet.bifold.fill" : c.icon
            let obj = draw(CGSize(width: s, height: s)) { g, sz in
                g.setShadow(offset: CGSize(width: 0, height: 8), blur: 16, color: UIColor.black.withAlphaComponent(0.55).cgColor)
                (self.sym(ic, sz.width * 0.7, UIColor(red: 0.62, green: 0.42, blue: 0.25, alpha: 1)) ?? self.sym("sparkles", sz.width * 0.7, .white))?
                    .draw(in: CGRect(origin: .zero, size: sz).insetBy(dx: sz.width * 0.08, dy: sz.width * 0.08))
            }
            b.parts.append(Part(img: obj, center: P(0.5, 0.15), appear: 0.05, anim: "bob", dur: 0.45))
            if !c.sub.isEmpty {
                let f = UIFont.systemFont(ofSize: W * 0.045, weight: .black)
                let tagI = label(c.sub, font: f, fg: .white, bg: .systemRed)
                b.parts.append(Part(img: tagI, center: P(0.64, 0.2), appear: 0.45, anim: "stamp", dur: 0.3, rot: -0.12))
            }
        default:    // circulo
            let v = (c.items.first ?? "").split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            let cx = CGFloat(v.count > 0 ? v[0] : 0.5), cy = CGFloat(v.count > 1 ? v[1] : 0.62)
            let rw = CGFloat(v.count > 2 ? v[2] : 0.6) * W, rh = CGFloat(v.count > 3 ? v[3] : 0.09) * H
            b.ringCenter = P(cx, cy)
            let steps = 12
            for k in 1...steps {
                let frac = CGFloat(k) / CGFloat(steps)
                b.ring.append(draw(CGSize(width: rw + 30, height: rh + 30)) { g, s in
                    g.setStrokeColor(y.cgColor); g.setLineWidth(9); g.setLineCap(.round)
                    let path = UIBezierPath()
                    let n = 80
                    let end = Int(CGFloat(n) * frac * 1.08)
                    for j in 0...max(1, end) {
                        let ang = -CGFloat.pi * 0.6 + 2 * .pi * CGFloat(j) / CGFloat(n)
                        let wob = 1 + 0.04 * sin(CGFloat(j) * 0.3)
                        let p = CGPoint(x: s.width / 2 + rw / 2 * cos(ang) * wob, y: s.height / 2 + rh / 2 * sin(ang) * (1 + CGFloat(j) * 0.0015))
                        j == 0 ? path.move(to: p) : path.addLine(to: p)
                    }
                    g.addPath(path.cgPath); g.strokePath()
                })
            }
        }
        return b
    }

    // MARK: quadro

    /// `raw` = quadro antes do tratamento de cor (para a miniatura "ANTES")
    func apply(_ img: CIImage, raw: CIImage, t: Double) -> CIImage {
        guard let b = built.first(where: { t >= $0.card.start && t < $0.card.end }) else { return img }
        let u = t - b.card.start, left = b.card.end - t
        let out0 = min(1, left / 0.3)
        var out = img
        // miniaturas ao vivo
        func thumb(_ src: CIImage, _ r: CGRect, _ e: Double, dim: Bool) {
            guard e > 0 else { return }
            let s = r.width / W
            var th = src.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY))).cropped(to: r)
            if dim { th = th.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.55, kCIInputContrastKey: 0.9, kCIInputBrightnessKey: -0.04]) }
            let k = 0.85 + 0.15 * Self.back(e)
            th = th.transformed(by: CGAffineTransform(translationX: -r.midX, y: -r.midY).concatenating(CGAffineTransform(scaleX: k, y: k)).concatenating(CGAffineTransform(translationX: r.midX, y: r.midY)))
            out = a(th, min(1, e) * out0).composited(over: out)
        }
        if let r = b.before { thumb(raw, r, Self.ease(u / 0.35), dim: true); if let f = b.beforeFrame { out = a(place(f, CGPoint(x: r.midX, y: r.midY)), Self.ease(u / 0.35) * out0).composited(over: out) } }
        if let r = b.after { let e = Self.ease((u - 0.6) / 0.35); thumb(img, r, e, dim: false); if let f = b.afterFrame, e > 0 { out = a(place(f, CGPoint(x: r.midX, y: r.midY)), e * out0).composited(over: out) } }

        for p in b.parts {
            if u >= p.vanish { continue }
            let e = (u - p.appear) / p.dur
            guard e > 0 else { continue }
            var im: CIImage
            switch p.anim {
            case "pop": im = place(p.img, p.center, scale: CGFloat(Self.back(e)), rot: p.rot)
            case "stamp": im = place(p.img, p.center, scale: CGFloat(1.6 - 0.6 * Self.ease(e)), rot: p.rot)
            case "spin": im = place(p.img, p.center, scale: CGFloat(Self.back(e)), rot: CGFloat(-0.12 - (1 - Self.ease(e / 1.5)) * 2.4))
            case "swing":
                let damp = exp(-3 * max(0, u - p.appear)) * sin(10 * max(0, u - p.appear))
                im = place(p.img, p.center, scale: CGFloat(Self.back(e * 2)), rot: p.rot + CGFloat(damp) * 0.35)
            case "bob":
                im = place(p.img, CGPoint(x: p.center.x, y: p.center.y + CGFloat(sin(u * 3.2)) * W * 0.012), scale: CGFloat(Self.back(e)), rot: CGFloat(sin(u * 2.1)) * 0.06)
            case "grow", "wipe":
                let full = place(p.img, p.center)
                let ex = full.extent
                im = full.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width * CGFloat(Self.ease(e)), height: ex.height))
            default:
                im = place(p.img, CGPoint(x: p.center.x, y: p.center.y - CGFloat(1 - Self.ease(e)) * 24))
            }
            out = a(im, min(1, e * 2) * out0).composited(over: out)
        }
        // risco vermelho
        if let (r, at) = b.strike, u > at {
            let e = Self.ease((u - at) / 0.3)
            let line = CIImage(color: CIColor(red: 0.95, green: 0.15, blue: 0.15)).cropped(to: CGRect(x: r.minX, y: r.minY, width: r.width * CGFloat(e), height: r.height))
            out = a(line.transformed(by: CGAffineTransform(translationX: 0, y: 0)), out0).composited(over: out)
        }
        // botão clicado e cursor
        if let pr = b.pressed, u >= b.clickAt {
            let s: CGFloat = u < b.clickAt + 0.12 ? 0.93 : 1
            out = a(place(pr, b.buttonCenter, scale: s), out0).composited(over: out)
        }
        if let cur = b.cursor, u > b.clickAt - 0.8, u < b.clickAt + 0.8 {
            let k = Self.ease((u - (b.clickAt - 0.8)) / 0.7)
            let p = CGPoint(x: b.cursorTo.x + W * 0.25 * CGFloat(1 - k), y: b.cursorTo.y - H * 0.1 * CGFloat(1 - k))
            let s: CGFloat = u > b.clickAt && u < b.clickAt + 0.12 ? 0.82 : 1
            out = a(cur.img.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: p.x - 6, y: p.y - cur.size.height * s + 6))), min(1, (b.clickAt + 0.8 - u) / 0.2) * out0).composited(over: out)
        }
        // círculo se desenhando
        if !b.ring.isEmpty {
            let k = min(b.ring.count - 1, Int(Double(b.ring.count) * min(1, u / 0.6)))
            out = a(place(b.ring[k], b.ringCenter), out0).composited(over: out)
        }
        return out
    }
}
