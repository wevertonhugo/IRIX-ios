import CoreImage
import UIKit

/// Estilo "Editor ao vivo": o vídeo encolhe para uma janela "PRÉVIA" e painéis se montam em volta
/// (prompt, análise com os números reais, chat, áudio, conteúdo, camadas), além da frase com desfoque,
/// notificação descendo do topo e a barra fixa "EDITANDO AO VIVO".
final class LiveUIRenderer {
    static let kinds: Set<String> = ["ui_prompt", "ui_analise", "ui_chat", "ui_audio", "ui_conteudo", "ui_camadas", "frase", "notificacao"]
    static let chapter: [String: String] = ["ui_prompt": "PROMPT", "ui_analise": "ANÁLISE", "ui_chat": "COMO FUNCIONA", "ui_audio": "EFEITOS",
                                            "ui_conteudo": "PRÉVIA", "ui_camadas": "CAMADAS"]

    struct Img { var img: CIImage; var size: CGSize }
    struct Built {
        var card: MotionCard
        var win: CGRect = .zero            // janela final (Core Image)
        var winMask: Img? = nil
        var winFrame: Img? = nil
        var parts: [(img: Img, at: CGPoint, appear: Double, anim: String, vanish: Double)] = []   // at = canto inferior esquerdo (CI)
        var typed: (img: Img, at: CGPoint, appear: Double, dur: Double)? = nil
        var seqA: [Img] = []; var seqAAt: CGPoint = .zero      // contadores
        var seqB: [Img] = []; var seqBAt: CGPoint = .zero
        var cursor: Img? = nil; var cursorTo: CGPoint = .zero; var clickAt: Double = 0
        var meters: [CGRect] = []
        var sweep: (CGRect, Double, Double)? = nil               // faixa, começo, duração
        var thumbs: [CGRect] = []
        var greenAt: Double = .infinity
    }
    private var built: [Built] = []
    let W: CGFloat, H: CGFloat
    let accent: UIColor
    let hud: Bool
    private var glyphs: [Character: Img] = [:]
    private var hudLeft: Img? = nil
    private var chapters: [(t: Double, img: Img)] = []
    private let frame: CGRect
    private let clear: CIImage

    init(_ tl: Timeline) {
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        frame = CGRect(x: 0, y: 0, width: W, height: H)
        accent = CaptionRenderer.color(hex: tl.cardColor ?? MotionCards.defaultColor) ?? .orange
        clear = CIImage(color: .clear).cropped(to: frame)
        hud = tl.liveHud ?? false
        let ui = (tl.cards ?? []).filter { Self.kinds.contains($0.kind) }.sorted { $0.start < $1.start }
        for c in ui { built.append(build(c)) }
        if hud { buildHud(ui) }
    }

    var isEmpty: Bool { built.isEmpty && !hud }

    // MARK: utilidades

    static func ease(_ x: Double) -> Double { let v = max(0, min(1, x)); return 1 - pow(1 - v, 3) }
    static func easeIO(_ x: Double) -> Double { let v = max(0, min(1, x)); return v < 0.5 ? 4 * v * v * v : 1 - pow(-2 * v + 2, 3) / 2 }
    private func a(_ i: CIImage, _ v: Double) -> CIImage { CardRenderer.alpha(i, v) }
    /// retângulo em frações (de cima para baixo) → coordenadas do Core Image
    private func R(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect { CGRect(x: x * W, y: H - (y + h) * H, width: w * W, height: h * H) }
    private func draw(_ size: CGSize, _ f: (CGContext, CGSize) -> Void) -> Img {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: CGSize(width: max(1, size.width), height: max(1, size.height)), format: fmt).image { f($0.cgContext, $0.format.bounds.size) }
        return Img(img: ui.cgImage.map { CIImage(cgImage: $0) } ?? clear, size: size)
    }
    private func at(_ i: Img, _ p: CGPoint) -> CIImage { i.img.transformed(by: CGAffineTransform(translationX: p.x, y: p.y)) }
    private func mono(_ s: CGFloat, _ w: UIFont.Weight = .semibold) -> UIFont { UIFont.monospacedSystemFont(ofSize: s, weight: w) }
    private func sym(_ n: String, _ s: CGFloat, _ c: UIColor) -> UIImage? {
        (UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: s, weight: .bold)) ?? UIImage(systemName: "sparkles"))?.withTintColor(c, renderingMode: .alwaysOriginal)
    }
    private func text(_ s: String, _ f: UIFont, _ c: UIColor = .white, kern: CGFloat = 0) -> Img {
        let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: c, .kern: kern]
        let sz = (s as NSString).size(withAttributes: attrs)
        return draw(CGSize(width: ceil(sz.width) + 4, height: ceil(f.lineHeight) + 2)) { _, _ in (s as NSString).draw(at: CGPoint(x: 2, y: 1), withAttributes: attrs) }
    }
    /// caixa com borda na cor de destaque (e brilho)
    private func box(_ size: CGSize, fill: UIColor = UIColor(white: 0.06, alpha: 0.92), radius: CGFloat? = nil, stroke: UIColor? = nil, glow: Bool = true) -> Img {
        let acc = stroke ?? accent
        return draw(size) { g, s in
            let r = radius ?? min(s.width, s.height) * 0.06
            let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 6, dy: 6), cornerRadius: r)
            g.setFillColor(fill.cgColor); g.addPath(p.cgPath); g.fillPath()
            if glow { g.saveGState(); g.setShadow(offset: .zero, blur: 10, color: acc.withAlphaComponent(0.9).cgColor) }
            g.setStrokeColor(acc.cgColor); g.setLineWidth(3); g.addPath(p.cgPath); g.strokePath()
            if glow { g.restoreGState() }
        }
    }
    private func chip(_ s: String, color: UIColor? = nil, filled: Bool = false, icon: String? = nil) -> Img {
        let col = color ?? accent
        let f = mono(W * 0.024, .bold)
        let tw = (s as NSString).size(withAttributes: [.font: f, .kern: 1.5]).width
        let ih: CGFloat = icon == nil ? 0 : f.lineHeight
        return draw(CGSize(width: tw + W * 0.035 + ih * 1.2, height: f.lineHeight * 1.7)) { g, sz in
            let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: sz).insetBy(dx: 1.5, dy: 1.5), cornerRadius: sz.height * 0.22)
            g.setFillColor((filled ? col : col.withAlphaComponent(0.16)).cgColor); g.addPath(p.cgPath); g.fillPath()
            g.setStrokeColor(col.cgColor); g.setLineWidth(2); g.addPath(p.cgPath); g.strokePath()
            if let icon { self.sym(icon, f.pointSize, filled ? .black : col)?.draw(in: CGRect(x: W * 0.016, y: (sz.height - ih) / 2, width: ih, height: ih)) }
            (s as NSString).draw(at: CGPoint(x: W * 0.017 + (icon == nil ? 0 : ih * 1.2), y: (sz.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: filled ? UIColor.black : UIColor.white, .kern: 1.5])
        }
    }
    private func mmss(_ s: Double) -> String { let r = Int(max(0, s).rounded()); return String(format: "%d:%02d", r / 60, r % 60) }

    // MARK: montagem

    private func windowParts(_ b: inout Built, _ r: CGRect) {
        b.win = r
        b.winMask = draw(r.size) { g, s in g.setFillColor(UIColor.white.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.width * 0.035).cgPath); g.fillPath() }
        let acc = accent
        b.winFrame = draw(CGSize(width: r.width + 24, height: r.height + 24)) { g, s in
            let rr = CGRect(x: 12, y: 12, width: r.width, height: r.height)
            g.saveGState(); g.setShadow(offset: .zero, blur: 14, color: acc.cgColor)
            g.setStrokeColor(acc.cgColor); g.setLineWidth(3.5)
            g.addPath(UIBezierPath(roundedRect: rr, cornerRadius: r.width * 0.035).cgPath); g.strokePath(); g.restoreGState()
            // cantos marcados
            let L = r.width * 0.09
            g.setStrokeColor(acc.cgColor); g.setLineWidth(6)
            for (x, y, dx, dy) in [(rr.minX - 4, rr.minY - 4, 1.0, 1.0), (rr.maxX + 4, rr.minY - 4, -1.0, 1.0), (rr.minX - 4, rr.maxY + 4, 1.0, -1.0), (rr.maxX + 4, rr.maxY + 4, -1.0, -1.0)] {
                g.move(to: CGPoint(x: x + CGFloat(dx) * L, y: y)); g.addLine(to: CGPoint(x: x, y: y)); g.addLine(to: CGPoint(x: x, y: y + CGFloat(dy) * L))
            }
            g.strokePath()
            // etiqueta
            let f = UIFont.monospacedSystemFont(ofSize: max(12, r.width * 0.045), weight: .bold)
            let lab = "● PRÉVIA"
            let tw = (lab as NSString).size(withAttributes: [.font: f]).width
            let cr = CGRect(x: rr.minX + r.width * 0.05, y: rr.minY + r.width * 0.05, width: tw + 16, height: f.lineHeight + 8)
            g.setFillColor(UIColor(white: 0, alpha: 0.7).cgColor); g.addPath(UIBezierPath(roundedRect: cr, cornerRadius: 6).cgPath); g.fillPath()
            (lab as NSString).draw(at: CGPoint(x: cr.minX + 8, y: cr.minY + 4), withAttributes: [.font: f, .foregroundColor: UIColor.white])
            g.setFillColor(UIColor.systemRed.cgColor); g.fillEllipse(in: CGRect(x: cr.minX + 8, y: cr.minY + 4 + f.lineHeight * 0.3, width: f.pointSize * 0.55, height: f.pointSize * 0.55))
        }
    }

    private func add(_ b: inout Built, _ i: Img, _ r: CGRect, _ appear: Double, _ anim: String = "up", vanish: Double = .infinity) {
        b.parts.append((i, CGPoint(x: r.minX, y: r.minY), appear, anim, vanish))
    }
    /// coloca a imagem com o canto de cima à esquerda em (x, y) frações de cima para baixo
    private func put(_ b: inout Built, _ i: Img, x: CGFloat, y: CGFloat, _ appear: Double, _ anim: String = "up", vanish: Double = .infinity) {
        add(&b, i, CGRect(x: x * W, y: H - y * H - i.size.height, width: i.size.width, height: i.size.height), appear, anim, vanish: vanish)
    }

    private func build(_ c: MotionCard) -> Built {
        var b = Built(card: c)
        let dur = c.end - c.start
        let acc = accent
        let green = UIColor(red: 0.2, green: 0.82, blue: 0.45, alpha: 1)
        switch c.kind {
        case "ui_prompt":
            windowParts(&b, R(0.07, 0.11, 0.42, 0.42))
            let bx = R(0.54, 0.11, 0.39, 0.42)
            add(&b, box(bx.size), bx, 0.35, "draw")
            let words = c.items.isEmpty ? ["APENAS", "1", "PROMPT"] : Array(c.items.prefix(3))
            var y: CGFloat = 0.15
            for (k, w) in words.enumerated() {
                let big = k == 1 || (words.count == 1)
                let f = big ? CaptionRenderer.uiFont("Anton", size: W * 0.2) : mono(W * 0.035, .heavy)
                let im = text(w.uppercased(), f, big ? acc : .white, kern: big ? 0 : 3)
                put(&b, im, x: 0.54 + (0.39 - im.size.width / W) / 2, y: y, 0.6 + Double(k) * 0.25, big ? "pop" : "up")
                y += im.size.height / H + 0.01
            }
            let bar = R(0.07, 0.58, 0.86, 0.075)
            add(&b, draw(bar.size) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 3, dy: 3), cornerRadius: s.height / 2)
                g.setFillColor(UIColor(white: 0.07, alpha: 0.95).cgColor); g.addPath(p.cgPath); g.fillPath()
                g.saveGState(); g.setShadow(offset: .zero, blur: 10, color: acc.cgColor); g.setStrokeColor(acc.cgColor); g.setLineWidth(3); g.addPath(p.cgPath); g.strokePath(); g.restoreGState()
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(x: s.width - s.height * 0.92, y: s.height * 0.14, width: s.height * 0.72, height: s.height * 0.72))
                self.sym("arrow.up", s.height * 0.32, .black)?.draw(in: CGRect(x: s.width - s.height * 0.75, y: s.height * 0.31, width: s.height * 0.38, height: s.height * 0.38))
                let f = self.mono(s.height * 0.38, .heavy)
                (">" as NSString).draw(at: CGPoint(x: s.height * 0.35, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: acc])
                let lf = self.mono(s.height * 0.2, .bold)
                g.setFillColor(acc.cgColor); g.fill(CGRect(x: s.height * 0.3, y: 0, width: ("PROMPT" as NSString).size(withAttributes: [.font: lf]).width + 12, height: lf.lineHeight + 2))
                ("PROMPT" as NSString).draw(at: CGPoint(x: s.height * 0.3 + 6, y: 1), withAttributes: [.font: lf, .foregroundColor: UIColor.black])
            }, bar, 0.25, "draw")
            let cmd = c.title.isEmpty ? "edita esse vídeo" : c.title
            let tf = mono(bar.height * 0.36, .medium)
            let ti = text(cmd, tf)
            let typeDur = min(1.6, max(0.6, Double(cmd.count) * 0.06))
            b.typed = (ti, CGPoint(x: bar.minX + bar.height * 0.75, y: bar.midY - ti.size.height / 2), 0.5, typeDur)
            b.clickAt = 0.6 + typeDur + 0.35
            b.cursorTo = CGPoint(x: bar.maxX - bar.height * 0.55, y: bar.midY)
            b.cursor = draw(CGSize(width: W * 0.07, height: W * 0.07)) { g, s in
                g.setShadow(offset: CGSize(width: 0, height: 2), blur: 5, color: UIColor.black.cgColor)
                self.sym("cursorarrow", s.width * 0.8, .white)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.08, dy: s.width * 0.08))
            }
            // depois do clique: marcas de pronto
            let ticks = ["CORTE", "MOTION", "SOM"]
            for (k, t) in ticks.enumerated() {
                let ch = chip(t, color: green, icon: "checkmark.circle.fill")
                add(&b, ch, CGRect(x: bar.minX + W * 0.02 + CGFloat(k) * W * 0.22, y: bar.minY - ch.size.height - H * 0.012, width: ch.size.width, height: ch.size.height), b.clickAt + 0.2 + Double(k) * 0.2, "pop")
            }
            let timer = chip("EM MINUTOS", color: green, filled: false, icon: "timer")
            add(&b, timer, CGRect(x: (W - timer.size.width) / 2, y: bar.minY - H * 0.12, width: timer.size.width, height: timer.size.height), b.clickAt + 0.9, "pop")

        case "ui_analise":
            let st = MotionCards.stats(c.top)
            let pnl = R(0.05, 0.12, 0.9, 0.63)
            add(&b, box(pnl.size), pnl, 0.25, "draw")
            put(&b, text("● ● ANÁLISE DO BRUTO", mono(W * 0.026, .bold), UIColor(white: 1, alpha: 0.8), kern: 2), x: 0.09, y: 0.14, 0.4)
            windowParts(&b, R(0.09, 0.19, 0.42, 0.42))
            put(&b, chip("VÍDEO BRUTO", icon: "film"), x: 0.56, y: 0.19, 0.5, "pop")
            put(&b, text("DURAÇÃO", mono(W * 0.022, .bold), UIColor(white: 1, alpha: 0.6), kern: 2), x: 0.58, y: 0.25, 0.6)
            // duração contando do bruto até o final
            let steps = 14
            let df = CaptionRenderer.uiFont("Anton", size: W * 0.1)
            for k in 0...steps {
                let v = st.raw + (st.final - st.raw) * Double(k) / Double(steps)
                b.seqA.append(text(mmss(v), df, k == steps ? green : .white))
            }
            b.seqAAt = CGPoint(x: 0.58 * W, y: H - 0.275 * H - (b.seqA.first?.size.height ?? 0))
            put(&b, chip("ERROS \(st.errors)", color: .systemRed, icon: "xmark"), x: 0.56, y: 0.37, 0.9, "pop")
            put(&b, chip("PAUSAS \(st.pauses)", color: .systemRed, icon: "waveform.path"), x: 0.56, y: 0.42, 1.1, "pop")
            let cf = CaptionRenderer.uiFont("Anton", size: W * 0.09)
            for k in 0...steps { b.seqB.append(text("\(Int((Double(st.cuts) * Double(k) / Double(steps)).rounded()))", cf, k == steps ? green : acc)) }
            b.seqBAt = CGPoint(x: 0.58 * W, y: H - 0.47 * H - (b.seqB.first?.size.height ?? 0))
            put(&b, text("CORTES", mono(W * 0.024, .bold), .white, kern: 2), x: 0.58 + 0.02 + (b.seqB.last?.size.width ?? 0) / W, y: 0.51, 0.9)
            // linha do tempo com os erros
            let tlr = R(0.09, 0.64, 0.82, 0.05)
            add(&b, draw(tlr.size) { g, s in
                var x: CGFloat = 0, j = 0
                while x < s.width {
                    let w = s.width * CGFloat([0.06, 0.09, 0.05, 0.11, 0.07][j % 5])
                    let bad = j % 3 == 1
                    g.setFillColor((bad ? UIColor.systemRed : acc).withAlphaComponent(0.85).cgColor)
                    g.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: 2, width: max(3, w - 4), height: s.height - 4), cornerRadius: 4).cgPath); g.fillPath()
                    if bad { self.sym("xmark", s.height * 0.35, .white)?.draw(in: CGRect(x: x + w / 2 - s.height * 0.2, y: s.height * 0.3, width: s.height * 0.4, height: s.height * 0.4)) }
                    x += w; j += 1
                }
            }, tlr, 0.55, "grow")
            b.sweep = (tlr, 0.7, dur * 0.65)
            b.greenAt = max(1.5, dur * 0.72)
            put(&b, chip("ANALISANDO O BRUTO", icon: "magnifyingglass"), x: 0.09, y: 0.705, 0.6, "up", vanish: b.greenAt)
            put(&b, chip("PRONTO", color: green, filled: true, icon: "checkmark"), x: 0.09, y: 0.705, b.greenAt, "pop")
            put(&b, chip(String(format: "%.0f s removidos", max(0, st.raw - st.final)), color: green), x: 0.6, y: 0.705, b.greenAt + 0.2, "pop")

        case "ui_chat":
            let pnl = R(0.06, 0.13, 0.88, 0.64)
            add(&b, box(pnl.size), pnl, 0.25, "draw")
            put(&b, text("● ● NOVA MENSAGEM", mono(W * 0.026, .bold), UIColor(white: 1, alpha: 0.85), kern: 2), x: 0.1, y: 0.15, 0.35)
            put(&b, chip("IA", color: green), x: 0.82, y: 0.148, 0.35)
            let inp = R(0.1, 0.2, 0.8, 0.06)
            add(&b, box(inp.size, fill: UIColor(white: 0.1, alpha: 0.95), radius: 12, glow: false), inp, 0.4)
            let msg = c.title.isEmpty ? "edita esse vídeo pra mim" : c.title
            let ti = text(msg, mono(inp.height * 0.36, .medium))
            let typeDur = min(1.8, max(0.6, Double(msg.count) * 0.06))
            b.typed = (ti, CGPoint(x: inp.minX + 22, y: inp.midY - ti.size.height / 2), 0.55, typeDur)
            windowParts(&b, R(0.27, 0.29, 0.4, 0.4))
            let foot = 0.55 + typeDur + 0.3
            put(&b, chip("DIGITANDO •••"), x: 0.1, y: 0.71, 0.5, "up", vanish: foot)
            put(&b, chip("ENVIADO", color: green, filled: true, icon: "checkmark"), x: 0.1, y: 0.71, foot, "pop")
            put(&b, chip("VÍDEO BRUTO", icon: "film"), x: 0.69, y: 0.32, foot + 0.3, "pop")

        case "ui_audio":
            windowParts(&b, R(0.21, 0.1, 0.58, 0.58))
            b.meters = [R(0.08, 0.2, 0.06, 0.38), R(0.86, 0.2, 0.06, 0.38)]
            let pnl = R(0.07, 0.73, 0.86, 0.12)
            add(&b, box(pnl.size), pnl, 0.35, "draw")
            let title = (c.title.isEmpty ? "EFEITO SONORO" : c.title).uppercased()
            add(&b, draw(CGSize(width: pnl.height * 0.7, height: pnl.height * 0.7)) { g, s in
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(origin: .zero, size: s))
                self.sym("speaker.wave.2.fill", s.width * 0.4, .black)?.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.22, dy: s.width * 0.22))
            }, CGRect(x: pnl.minX + pnl.height * 0.2, y: pnl.minY + pnl.height * 0.15, width: pnl.height * 0.7, height: pnl.height * 0.7), 0.5, "pop")
            put(&b, text(title, UIFont.systemFont(ofSize: W * 0.045, weight: .black), .white), x: 0.29, y: 0.742, 0.65)
            let wave = R(0.29, 0.8, 0.6, 0.035)
            add(&b, draw(wave.size) { g, s in
                var x: CGFloat = 0
                while x < s.width { let h = s.height * CGFloat(0.2 + 0.8 * abs(sin(Double(x) * 0.09) * cos(Double(x) * 0.023))); g.setFillColor(UIColor(red: 0.3, green: 0.9, blue: 0.6, alpha: 1).cgColor); g.fill(CGRect(x: x, y: (s.height - h) / 2, width: 3, height: h)); x += 6 }
                g.setFillColor(acc.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(x: s.width * 0.4, y: 0, width: s.width * 0.2, height: s.height), cornerRadius: 5).cgPath); g.fillPath()
                let f = UIFont.monospacedSystemFont(ofSize: s.height * 0.5, weight: .bold)
                ("SFX" as NSString).draw(at: CGPoint(x: s.width * 0.45, y: (s.height - f.lineHeight) / 2), withAttributes: [.font: f, .foregroundColor: UIColor.black])
            }, wave, 0.7, "grow")
            b.sweep = (wave, 0.8, dur * 0.7)

        case "ui_conteudo":
            let pnl = R(0.06, 0.09, 0.88, 0.3)
            add(&b, box(pnl.size), pnl, 0.2, "draw")
            put(&b, text("● " + (c.title.isEmpty ? "CONTEÚDO" : c.title.uppercased()), mono(W * 0.026, .bold), .white, kern: 2), x: 0.1, y: 0.11, 0.35)
            put(&b, chip("VÍDEO"), x: 0.78, y: 0.105, 0.35)
            b.thumbs = [R(0.1, 0.17, 0.24, 0.17), R(0.38, 0.17, 0.24, 0.17), R(0.66, 0.17, 0.24, 0.17)]
            let play = R(0.42, 0.205, 0.16, 0.1)
            add(&b, draw(play.size) { g, s in
                g.setFillColor(UIColor(red: 0.95, green: 0.1, blue: 0.1, alpha: 1).cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height * 0.28).cgPath); g.fillPath()
                g.setFillColor(UIColor.white.cgColor)
                g.move(to: CGPoint(x: s.width * 0.42, y: s.height * 0.28)); g.addLine(to: CGPoint(x: s.width * 0.42, y: s.height * 0.72)); g.addLine(to: CGPoint(x: s.width * 0.62, y: s.height * 0.5)); g.fillPath()
            }, play, 1.2, "pop")
            let prog = R(0.1, 0.36, 0.8, 0.01)
            add(&b, draw(prog.size) { g, s in g.setFillColor(UIColor.systemRed.cgColor); g.fill(CGRect(origin: .zero, size: s)) }, prog, 1.4, "grow")
            windowParts(&b, R(0.3, 0.45, 0.4, 0.4))

        case "ui_camadas":
            windowParts(&b, R(0.07, 0.12, 0.5, 0.5))
            let pnl = R(0.61, 0.16, 0.33, 0.3)
            add(&b, box(pnl.size), pnl, 0.3, "draw")
            put(&b, text("● CAMADAS", mono(W * 0.026, .bold), acc, kern: 2), x: 0.64, y: 0.18, 0.4)
            let items = c.items.isEmpty ? ["CORTE", "MOTION", "SOM"] : Array(c.items.prefix(4))
            for (k, it) in items.enumerated() {
                let done = 1.0 + Double(k) * 0.45
                put(&b, chip(it.uppercased(), icon: "circle"), x: 0.64, y: 0.235 + CGFloat(k) * 0.055, 0.5 + Double(k) * 0.12, "up", vanish: done)
                put(&b, chip(it.uppercased(), color: green, icon: "checkmark.circle.fill"), x: 0.64, y: 0.235 + CGFloat(k) * 0.055, done, "pop")
            }
            let ed = R(0.07, 0.68, 0.86, 0.15)
            add(&b, box(ed.size), ed, 0.4, "draw")
            put(&b, text("LINHA DO TEMPO", mono(W * 0.022, .bold), UIColor(white: 1, alpha: 0.7), kern: 2), x: 0.1, y: 0.695, 0.5)
            let cols: [UIColor] = [acc, UIColor(red: 0.45, green: 0.35, blue: 0.95, alpha: 1), UIColor(red: 0.2, green: 0.75, blue: 0.6, alpha: 1)]
            for k in 0..<3 {
                let r = R(0.1, 0.725 + CGFloat(k) * 0.03, 0.8, 0.022)
                add(&b, draw(r.size) { g, s in
                    var x: CGFloat = 0, j = 0
                    while x < s.width { let w = s.width * CGFloat([0.14, 0.2, 0.1, 0.24, 0.16][(j + k) % 5]); g.setFillColor(cols[k].cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(x: x, y: 0, width: max(4, w - 4), height: s.height), cornerRadius: 4).cgPath); g.fillPath(); x += w; j += 1 }
                }, r, 0.6 + Double(k) * 0.15, "grow")
            }
            b.sweep = (R(0.1, 0.72, 0.8, 0.095), 0.7, dur * 0.75)

        case "frase":
            let t = c.title.isEmpty ? "Editto" : c.title
            let f = UIFont.systemFont(ofSize: W * 0.07, weight: .heavy)
            let para = NSMutableParagraphStyle(); para.alignment = .center; para.lineHeightMultiple = 0.95
            let attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: UIColor.white, .paragraphStyle: para]
            let br = (t as NSString).boundingRect(with: CGSize(width: W * 0.84, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            let im = draw(CGSize(width: W * 0.84, height: ceil(br.height) + 8)) { g, s in
                g.setShadow(offset: .zero, blur: 12, color: UIColor.black.withAlphaComponent(0.6).cgColor)
                (t as NSString).draw(with: CGRect(x: 0, y: 4, width: s.width, height: s.height), options: [.usesLineFragmentOrigin], attributes: attrs, context: nil)
            }
            add(&b, im, CGRect(x: W * 0.08, y: (H - im.size.height) / 2, width: im.size.width, height: im.size.height), 0.2, "pop")

        default:    // notificacao
            let name = c.title.isEmpty ? "Seguidor" : c.title
            let msg = c.sub.isEmpty ? "Comentou no seu vídeo" : c.sub
            let r = R(0.04, 0.055, 0.92, 0.085)
            let im = draw(r.size) { g, s in
                let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 2, dy: 2), cornerRadius: s.height * 0.28)
                g.setFillColor(UIColor(white: 0.15, alpha: 0.92).cgColor); g.addPath(p.cgPath); g.fillPath()
                let ic = s.height * 0.62
                g.setFillColor(acc.cgColor); g.fillEllipse(in: CGRect(x: s.height * 0.2, y: (s.height - ic) / 2, width: ic, height: ic))
                let inf = UIFont.systemFont(ofSize: ic * 0.45, weight: .heavy)
                let ini = String(name.prefix(1)).uppercased()
                let iw = (ini as NSString).size(withAttributes: [.font: inf]).width
                (ini as NSString).draw(at: CGPoint(x: s.height * 0.2 + (ic - iw) / 2, y: (s.height - inf.lineHeight) / 2), withAttributes: [.font: inf, .foregroundColor: UIColor.white])
                let nf = UIFont.systemFont(ofSize: s.height * 0.24, weight: .bold), mf = UIFont.systemFont(ofSize: s.height * 0.22, weight: .regular)
                (name as NSString).draw(in: CGRect(x: s.height * 1.0, y: s.height * 0.15, width: s.width - s.height * 1.2, height: nf.lineHeight), withAttributes: [.font: nf, .foregroundColor: UIColor.white])
                (msg as NSString).draw(in: CGRect(x: s.height * 1.0, y: s.height * 0.15 + nf.lineHeight, width: s.width - s.height * 1.2, height: mf.lineHeight * 1.1), withAttributes: [.font: mf, .foregroundColor: UIColor(white: 1, alpha: 0.8)])
            }
            add(&b, im, r, 0, "drop")
        }
        return b
    }

    private func buildHud(_ ui: [MotionCard]) {
        let f = mono(W * 0.022, .bold)
        for ch in "0123456789:" { glyphs[ch] = text(String(ch), f, UIColor(white: 1, alpha: 0.85)) }
        hudLeft = text("EDITANDO AO VIVO", f, UIColor(white: 1, alpha: 0.85), kern: 2)
        var n = 1
        chapters.append((0, text("01 AO VIVO", f, UIColor(white: 1, alpha: 0.85), kern: 2)))
        for c in ui {
            guard let name = Self.chapter[c.kind] else { continue }
            n += 1
            chapters.append((c.start, text(String(format: "%02d ", n) + name, f, UIColor(white: 1, alpha: 0.85), kern: 2)))
        }
    }

    // MARK: quadro

    func apply(_ img0: CIImage, t: Double) -> CIImage {
        var out = img0.cropped(to: frame)
        if let b = built.first(where: { t >= $0.card.start && t < $0.card.end }) { out = render(b, out, t) }
        if hud { out = drawHud(out, t) }
        return out
    }

    private func drawHud(_ img: CIImage, _ t: Double) -> CIImage {
        var out = img
        let y = H - H * 0.03
        let pulse = 0.55 + 0.45 * abs(sin(t * 3))
        let dot = CIImage(color: CIColor(red: 1, green: 0.2, blue: 0.2, alpha: pulse)).cropped(to: CGRect(x: W * 0.035, y: y - W * 0.008, width: W * 0.014, height: W * 0.014))
        out = dot.composited(over: out)
        var x = W * 0.06
        if let l = hudLeft { out = at(l, CGPoint(x: x, y: y - l.size.height / 2)).composited(over: out); x += l.size.width + W * 0.02 }
        let tot = Int(t * 100)
        let s = String(format: "%02d:%02d:%02d", tot / 6000, (tot / 100) % 60, tot % 100)
        for ch in s { if let g = glyphs[ch] { out = at(g, CGPoint(x: x, y: y - g.size.height / 2)).composited(over: out); x += g.size.width - 3 } }
        if let ch = chapters.last(where: { $0.t <= t + 0.01 }) { out = at(ch.img, CGPoint(x: W * 0.965 - ch.img.size.width, y: y - ch.img.size.height / 2)).composited(over: out) }
        return out
    }

    private func render(_ b: Built, _ img: CIImage, _ t: Double) -> CIImage {
        let c = b.card
        let u = t - c.start, left = c.end - t
        let k = c.kind
        var out: CIImage

        if k == "notificacao" {
            out = img
            for p in b.parts {
                let inE = Self.ease(u / 0.45), outE = Self.ease(left / 0.4)
                let dy = (1 - min(inE, outE)) * (p.img.size.height + H * 0.07)
                out = at(p.img, CGPoint(x: p.at.x, y: p.at.y + dy)).composited(over: out)
            }
            return out
        }
        if k == "frase" {
            let e = Self.ease(u / 0.35) * min(1, left / 0.3)
            let blurred = img.clampedToExtent().applyingGaussianBlur(sigma: 28 * e).cropped(to: frame).applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6 * e])
            out = blurred
            for p in b.parts {
                // letras surgindo da esquerda para a direita
                let r = max(0, min(1, (u - p.appear) / 0.9))
                let ex = CGRect(x: p.at.x, y: p.at.y, width: p.img.size.width, height: p.img.size.height)
                let im = at(p.img, p.at).cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width * CGFloat(r), height: ex.height))
                out = a(im, min(1, left / 0.3)).composited(over: out)
            }
            return out
        }

        // fundo escuro com grade e brilho
        let inE = Self.easeIO(u / 0.55), outE = Self.easeIO(left / 0.5)
        let m = min(inE, outE)                 // 0 = tela cheia, 1 = janela
        let bg = CIImage(color: CIColor(red: 0.045, green: 0.04, blue: 0.04)).cropped(to: frame)
        let glow = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: W * 0.5, y: H * 0.55), "inputRadius0": 0, "inputRadius1": W * 0.9,
                                                                   "inputColor0": CIColor(color: accent.withAlphaComponent(0.16)), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!.cropped(to: frame)
        out = glow.composited(over: bg)
        // painéis (aparecem depois que a janela encolheu)
        let pa = min(1, left / 0.35)
        for p in b.parts {
            if u >= p.vanish { continue }
            let e = Self.ease((u - p.appear) / (p.anim == "grow" ? 0.8 : 0.35))
            guard e > 0.001 else { continue }
            var im = at(p.img, p.at)
            let ex = im.extent
            switch p.anim {
            case "pop":
                let s = 0.8 + 0.2 * e + 0.06 * sin(.pi * e)
                im = im.transformed(by: CGAffineTransform(translationX: -ex.midX, y: -ex.midY).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: ex.midX, y: ex.midY)))
                im = a(im, e * pa)
            case "grow":
                im = a(im.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width * CGFloat(e), height: ex.height)), pa)
            case "draw":
                // a borda se desenha (de cima para baixo) e o fundo entra junto
                let h = ex.height * CGFloat(e)
                im = a(im.cropped(to: CGRect(x: ex.minX, y: ex.maxY - h, width: ex.width, height: h)), pa * (0.4 + 0.6 * e))
            default:
                im = a(im.transformed(by: CGAffineTransform(translationX: 0, y: -CGFloat(1 - e) * 22)), e * pa)
            }
            out = im.composited(over: out)
        }
        // texto digitado
        if let ty = b.typed {
            let r = max(0, min(1, (u - ty.appear) / ty.dur))
            if r > 0 {
                let im = at(ty.img, ty.at)
                let ex = im.extent
                out = a(im.cropped(to: CGRect(x: ex.minX, y: ex.minY, width: ex.width * CGFloat(r), height: ex.height)), pa).composited(over: out)
                if r < 1 || Int(u * 2.5) % 2 == 0 {
                    let caret = CIImage(color: CIColor(color: accent)).cropped(to: CGRect(x: ex.minX + ex.width * CGFloat(r) + 2, y: ex.minY + 4, width: 3, height: ex.height - 8))
                    out = a(caret, pa).composited(over: out)
                }
            }
        }
        // contadores
        func seq(_ s: [Img], _ p: CGPoint, from: Double, to: Double) {
            guard !s.isEmpty, u > from - 0.3 else { return }
            let r = max(0, min(1, (u - from) / max(0.3, to - from)))
            let i = s[min(s.count - 1, Int((Double(s.count - 1) * r).rounded()))]
            out = a(at(i, p), pa * Self.ease((u - from + 0.3) / 0.3)).composited(over: out)
        }
        seq(b.seqA, b.seqAAt, from: 0.8, to: b.greenAt - 0.1)
        seq(b.seqB, b.seqBAt, from: 0.9, to: b.greenAt - 0.1)
        // medidores de volume
        for (j, r) in b.meters.enumerated() {
            let n = 14
            let lvl = 0.35 + 0.6 * abs(sin(u * 7.3 + Double(j) * 1.7) * cos(u * 3.1 + Double(j)))
            for q in 0..<n where Double(q) / Double(n) < lvl {
                let col: CIColor = q > n * 3 / 4 ? CIColor(red: 1, green: 0.3, blue: 0.2) : q > n / 2 ? CIColor(color: accent) : CIColor(red: 0.25, green: 0.85, blue: 0.5)
                let cell = CIImage(color: col).cropped(to: CGRect(x: r.minX, y: r.minY + r.height * CGFloat(q) / CGFloat(n), width: r.width, height: r.height / CGFloat(n) - 4))
                out = a(cell, pa * Self.ease((u - 0.5) / 0.3)).composited(over: out)
            }
        }
        // agulha andando
        if let (r, from, d) = b.sweep, u > from {
            let x = r.minX + r.width * CGFloat(min(1, (u - from) / max(0.5, d)))
            out = a(CIImage(color: .white).cropped(to: CGRect(x: x - 1.5, y: r.minY - 6, width: 3, height: r.height + 12)), pa).composited(over: out)
        }
        // janela com o vídeo (encolhe de tela cheia até o lugar, com leve inclinação 3D)
        if b.win.width > 0 {
            let r = CGRect(x: b.win.minX * CGFloat(m), y: b.win.minY * CGFloat(m), width: W + (b.win.width - W) * CGFloat(m), height: H + (b.win.height - H) * CGFloat(m))
            var v = img.transformed(by: CGAffineTransform(scaleX: r.width / W, y: r.height / H).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)))
            if let mk = b.winMask, m > 0.02 {
                let mask = mk.img.transformed(by: CGAffineTransform(scaleX: r.width / mk.size.width, y: r.height / mk.size.height).concatenating(CGAffineTransform(translationX: r.minX, y: r.minY)))
                v = v.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
            }
            v = v.cropped(to: r)
            let tilt = CGFloat(sin(.pi * min(1, m * 1.0)) * (m < 0.999 ? 1 : 0)) * r.width * 0.05
            if tilt > 0.5 {
                v = v.applyingFilter("CIPerspectiveTransform", parameters: [
                    "inputTopLeft": CIVector(x: r.minX + tilt, y: r.maxY - tilt * 0.5), "inputTopRight": CIVector(x: r.maxX - tilt * 0.3, y: r.maxY),
                    "inputBottomLeft": CIVector(x: r.minX + tilt, y: r.minY + tilt * 0.5), "inputBottomRight": CIVector(x: r.maxX - tilt * 0.3, y: r.minY)])
            }
            out = v.composited(over: out)
            if let fr = b.winFrame, m > 0.6 {
                let pulse = 0.75 + 0.25 * sin(u * 4)
                let fi = fr.img.transformed(by: CGAffineTransform(scaleX: (r.width + 24) / fr.size.width, y: (r.height + 24) / fr.size.height).concatenating(CGAffineTransform(translationX: r.minX - 12, y: r.minY - 12)))
                out = a(fi, Double(min(1, (m - 0.6) / 0.4)) * pulse).composited(over: out)
            }
        }
        // miniaturas do próprio vídeo
        for (j, r) in b.thumbs.enumerated() {
            let e = Self.ease((u - 0.45 - Double(j) * 0.15) / 0.35) * pa
            guard e > 0 else { continue }
            let s = max(r.width / W, r.height / H)
            var th = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            th = th.transformed(by: CGAffineTransform(translationX: r.midX - th.extent.midX, y: r.midY - th.extent.midY)).cropped(to: r)
            if j != 1 { th = th.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.6]) }
            out = a(th, e).composited(over: out)
        }
        // cursor clicando
        if let cur = b.cursor, u > b.clickAt - 0.9, u < b.clickAt + 0.6 {
            let kk = Self.ease((u - (b.clickAt - 0.9)) / 0.8)
            let p = CGPoint(x: b.cursorTo.x + W * 0.2 * CGFloat(1 - kk), y: b.cursorTo.y - H * 0.08 * CGFloat(1 - kk))
            let pressed = u > b.clickAt && u < b.clickAt + 0.14
            let s: CGFloat = pressed ? 0.82 : 1
            let im = cur.img.transformed(by: CGAffineTransform(scaleX: s, y: s).concatenating(CGAffineTransform(translationX: p.x - 4, y: p.y - cur.size.height * s + 4)))
            out = a(im, min(1, (b.clickAt + 0.6 - u) / 0.2)).composited(over: out)
        }
        return out.cropped(to: frame)
    }
}
