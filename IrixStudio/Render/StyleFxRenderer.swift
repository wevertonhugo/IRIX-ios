import CoreImage
import UIKit
import Vision

/// Estilos de edição inspirados nos anúncios: texto gigante atrás do corpo, título com fontes misturadas,
/// letras recortadas, colagem em papel, sol atrás da cabeça, faixa diagonal, nuvem de palavras, aproximação lenta,
/// contorno desenhado à mão, rastreio do rosto, esqueleto do corpo e da mão, objeto na ponta do dedo,
/// ondas de som com etiqueta e explosão de elementos. Cada um tem a sua cor (paleta completa).
final class StyleFxRenderer {
    struct Info { let id: String; let name: String; let color: String?; let icon: String; let tracking: Bool }
    static let items: [Info] = [
        Info(id: "st_atras", name: "Texto atrás", color: "#FF5A1F", icon: "textformat.size", tracking: false),
        Info(id: "st_titulo", name: "Título misto", color: "#FFC83D", icon: "textformat", tracking: false),
        Info(id: "st_recorte", name: "Letras recortadas", color: "#E63946", icon: "scissors", tracking: false),
        Info(id: "st_colagem", name: "Colagem em papel", color: "#D9A12B", icon: "doc.richtext", tracking: false),
        Info(id: "st_sol", name: "Sol atrás", color: "#FFFFFF", icon: "sun.max.fill", tracking: false),
        Info(id: "st_faixa", name: "Faixa diagonal", color: "#B0123A", icon: "line.diagonal", tracking: false),
        Info(id: "st_nuvem", name: "Nuvem de palavras", color: "#FF5A1F", icon: "text.word.spacing", tracking: false),
        Info(id: "st_dolly", name: "Aproximação lenta", color: nil, icon: "arrow.up.left.and.arrow.down.right", tracking: false),
        Info(id: "st_contorno", name: "Contorno à mão", color: "#E0283C", icon: "scribble", tracking: true),
        Info(id: "st_rosto", name: "Rastreio do rosto", color: "#FFFFFF", icon: "faceid", tracking: true),
        Info(id: "st_corpo", name: "Esqueleto", color: "#FF8A1F", icon: "figure.stand", tracking: true),
        Info(id: "st_dedo", name: "Objeto no dedo", color: "#FF6A1A", icon: "hand.point.up.left.fill", tracking: true),
        Info(id: "st_ondas", name: "Ondas de som", color: "#FF9A2F", icon: "waveform", tracking: false),
        Info(id: "st_explosao", name: "Explosão de elementos", color: "#FF6A1A", icon: "sparkles", tracking: false),
        Info(id: "st_painel", name: "Painel de editor", color: "#FF5A1F", icon: "cursorarrow.rays", tracking: false),
        Info(id: "st_maos", name: "Câmera nas mãos 360°", color: "#E8B931", icon: "hand.raised.fill", tracking: true),
    ]
    static func isStyle(_ kind: String) -> Bool { kind.hasPrefix("st_") }
    static func info(_ kind: String) -> Info? { items.first { $0.id == kind } }
    /// camadas da montagem do dia (não aparecem na galeria; entram sozinhas na montagem)
    static let montageNames = ["st_look": "Visual documentário", "st_hora": "Relógio", "st_capitulo": "Capítulo", "st_abertura": "Título de abertura", "st_fim": "Texto final",
                               "st_serie": "Selo da série", "st_il": "Ilustração animada", "st_borrado": "Desfoque (visão borrada)", "st_cta": "Chamada em pílula"]
    static func name(_ kind: String) -> String { info(kind)?.name ?? montageNames[kind] ?? kind }

    struct Img { var img: CIImage; var size: CGSize }
    struct Built {
        var card: MotionCard
        var color: UIColor
        var lines: [Img] = []
        var letters: [Img] = []
        var extra: [Img] = []
        var band: CIImage? = nil
        var doodles: [CIImage] = []
        var scatter: [(CGPoint, Double)] = []
        var models: [[Img]] = []
    }
    private var built: [Built] = []
    let W: CGFloat, H: CGFloat
    private let frame: CGRect
    private let clear: CIImage
    private let tl: Timeline
    private var lastTip: CGPoint?
    private let handCam = HandCam()
    private var lastFace: CGRect?

    init(_ tl: Timeline) {
        self.tl = tl
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        frame = CGRect(x: 0, y: 0, width: W, height: H)
        clear = CIImage(color: .clear).cropped(to: frame)
        for c in tl.cards ?? [] where Self.isStyle(c.kind) { built.append(build(c)) }
    }
    var isEmpty: Bool { built.isEmpty }
    func active(_ t: Double) -> Bool { built.contains { t >= $0.card.start && t < $0.card.end } }

    static func color(_ c: MotionCard) -> UIColor {
        CaptionRenderer.color(hex: c.color ?? info(c.kind)?.color ?? (montageNames[c.kind] != nil ? "#E8B931" : MotionCards.defaultColor)) ?? .orange
    }

    /// prévia de um estilo num quadro (galeria de efeitos)
    static func preview(_ kind: String, _ img: CIImage, color: String?) -> CIImage {
        let W = Int(img.extent.width), H = Int(img.extent.height)
        let base = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        var tl = Timeline(sourceWidth: W, sourceHeight: H, width: W, height: H, fps: 30, clips: [])
        var c = MotionCard(kind: kind, start: 0, end: 10, push: 0)
        c.color = color
        switch kind {
        case "st_titulo": c.title = "O ESTILO"; c.sub = "das"; c.top = "PALAVRAS"; c.tag = "1"
        case "st_recorte", "st_colagem": c.title = "DIFERENTE"
        case "st_sol": c.title = "mais limpo e calmo"
        case "st_faixa": c.title = "ALGO MAIS ESPORTIVO"; c.sub = "Cada curva te deixa mais rápido"
        case "st_nuvem": c.title = "ANIMAÇÕES DINÂMICAS"; c.items = ["IDEIA", "RITMO", "SENTIDO", "ATENÇÃO", "EDIÇÃO", "GRAVIDADE"]
        case "st_contorno": c.title = "e dos elementos"
        case "st_ondas": c.items = ["WHOOSH", "IMPACTO", "POP"]
        case "st_dedo": c.icon = "robo"
        case "st_atras": c.title = "SÓ PALAVRAS"; c.highlight = "SÓ"
        default: break
        }
        tl.cards = [c]
        return StyleFxRenderer(tl).apply(base, t: kind == "st_dolly" ? 6 : 2.2)
    }

    // MARK: desenho

    static func ease(_ x: Double) -> Double { let v = max(0, min(1, x)); return 1 - pow(1 - v, 3) }
    static func spring(_ x: Double) -> Double {
        let v = max(0, min(1, x))
        return 1 - exp(-6 * v) * cos(9 * v)
    }
    private func alpha(_ i: CIImage, _ a: Double) -> CIImage { CardRenderer.alpha(i, a) }
    private func place(_ i: Img, center: CGPoint, scale s: CGFloat = 1, rotate r: CGFloat = 0) -> CIImage {
        i.img.transformed(by: CGAffineTransform(translationX: -i.size.width / 2, y: -i.size.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: r)).concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
    }
    static func font(_ names: [String], _ size: CGFloat, weight: UIFont.Weight = .black) -> UIFont {
        for n in names { if let f = UIFont(name: n, size: size) { return f } }
        return .systemFont(ofSize: size, weight: weight)
    }
    private func text(_ s: String, _ f: UIFont, _ color: UIColor, stroke: UIColor? = nil, strokeW: CGFloat = 0, kern: CGFloat = 0, shadow: Bool = false) -> Img {
        var attrs: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: color, .kern: kern]
        let a = NSAttributedString(string: s, attributes: attrs)
        let sz = a.size()
        let pad = max(strokeW * 2, shadow ? f.pointSize * 0.25 : 4)
        let size = CGSize(width: ceil(sz.width + pad * 2), height: ceil(sz.height + pad * 2))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            if shadow { ctx.cgContext.setShadow(offset: CGSize(width: 0, height: f.pointSize * 0.04), blur: f.pointSize * 0.15, color: UIColor.black.withAlphaComponent(0.6).cgColor) }
            if let stroke, strokeW > 0 {
                attrs[.strokeColor] = stroke; attrs[.strokeWidth] = strokeW / f.pointSize * 100 * 2
                NSAttributedString(string: s, attributes: attrs).draw(at: CGPoint(x: pad, y: pad))
                attrs[.strokeWidth] = 0
            }
            NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: color, .kern: kern]).draw(at: CGPoint(x: pad, y: pad))
        }
        return Img(img: CIImage(cgImage: ui.cgImage!), size: size)
    }
    /// desenha em um quadro transparente do tamanho do vídeo (coordenadas do UIKit: topo = 0)
    private func canvas(_ draw: (CGContext) -> Void) -> CIImage {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: frame.size, format: fmt).image { draw($0.cgContext) }
        return CIImage(cgImage: ui.cgImage!)
    }
    static func contrast(_ c: UIColor) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        c.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b > 0.6 ? UIColor(white: 0.08, alpha: 1) : .white
    }
    private func gray(_ i: CIImage, _ k: Double) -> CIImage {
        i.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - k, kCIInputContrastKey: 1 + 0.18 * k])
    }

    /// letras de bilhete: cada letra num pedaço de papel com cor e fonte diferentes
    static func ransomLetters(_ s: String, height h: CGFloat, accent: UIColor, seed: Int = 7) -> [UIImage] {
        let papers: [UIColor] = [accent, .white, UIColor(red: 1, green: 0.88, blue: 0.3, alpha: 1), UIColor(white: 0.08, alpha: 1),
                                 UIColor(red: 0.95, green: 0.91, blue: 0.82, alpha: 1), accent.withAlphaComponent(0.85), UIColor(red: 0.12, green: 0.32, blue: 0.75, alpha: 1)]
        let fonts = [["AvenirNextCondensed-Heavy"], ["Georgia-Bold"], ["Courier-Bold"], ["Futura-CondensedExtraBold", "Futura-Bold"], ["AmericanTypewriter-Bold"], ["Inter-Black", "Inter Black"], ["Didot-Bold"], ["MarkerFelt-Wide"]]
        var out: [UIImage] = []
        var rnd = UInt64(seed)
        func next() -> Double { rnd = rnd &* 6364136223846793005 &+ 1442695040888963407; return Double(rnd >> 33) / Double(1 << 31) }
        for (i, ch) in s.enumerated() {
            if ch == " " { out.append(UIImage()); continue }
            let paper = papers[(i * 3 + Int(next() * 5)) % papers.count]
            let f = font(fonts[(i * 5 + Int(next() * 7)) % fonts.count], h * CGFloat(0.72 + next() * 0.22))
            let ink = contrast(paper)
            let a = NSAttributedString(string: String(ch), attributes: [.font: f, .foregroundColor: ink])
            let sz = a.size()
            let w = max(sz.width + h * 0.22, h * 0.55), hh = h * CGFloat(0.95 + next() * 0.15)
            let rot = CGFloat(next() - 0.5) * 0.28
            let side = ceil(max(w, hh) * 1.25)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            out.append(UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { ctx in
                let g = ctx.cgContext
                g.translateBy(x: side / 2, y: side / 2); g.rotate(by: rot)
                let r = CGRect(x: -w / 2, y: -hh / 2, width: w, height: hh)
                g.setShadow(offset: CGSize(width: 2, height: 3), blur: 4, color: UIColor.black.withAlphaComponent(0.35).cgColor)
                // borda irregular de papel rasgado
                let p = UIBezierPath()
                let n = 10
                for k in 0..<n * 4 {
                    let side4 = k / n, f0 = CGFloat(k % n) / CGFloat(n)
                    let j = CGFloat(next() - 0.5) * h * 0.04
                    let pt: CGPoint
                    switch side4 {
                    case 0: pt = CGPoint(x: r.minX + r.width * f0, y: r.minY + j)
                    case 1: pt = CGPoint(x: r.maxX + j, y: r.minY + r.height * f0)
                    case 2: pt = CGPoint(x: r.maxX - r.width * f0, y: r.maxY + j)
                    default: pt = CGPoint(x: r.minX + j, y: r.maxY - r.height * f0)
                    }
                    if k == 0 { p.move(to: pt) } else { p.addLine(to: pt) }
                }
                p.close(); paper.setFill(); p.fill()
                g.setShadow(offset: .zero, blur: 0, color: nil)
                a.draw(at: CGPoint(x: -sz.width / 2, y: -sz.height / 2))
            })
        }
        return out
    }

    // MARK: montagem

    private func build(_ c: MotionCard) -> Built {
        let col = Self.color(c)
        var b = Built(card: c, color: col)
        switch c.kind {
        case "st_atras":
            let words = c.title.uppercased().split(separator: " ").map(String.init)
            var lines: [String] = []
            var cur = ""
            for w in words { if cur.isEmpty { cur = w } else if (cur + " " + w).count <= 9 { cur += " " + w } else { lines.append(cur); cur = w } }
            if !cur.isEmpty { lines.append(cur) }
            let f0 = Self.font(["AvenirNextCondensed-Heavy", "Futura-CondensedExtraBold"], W * 0.26)
            var imgs = lines.prefix(3).map { text($0, f0, col) }
            let widest = imgs.map(\.size.width).max() ?? 1
            if widest > W * 0.94 {
                let f = Self.font(["AvenirNextCondensed-Heavy", "Futura-CondensedExtraBold"], W * 0.26 * W * 0.94 / widest)
                imgs = lines.prefix(3).map { text($0, f, col) }
            }
            b.lines = imgs
            // palavra riscada (ex.: "SÓ" cortado por uma linha)
            let strike = c.highlight.uppercased().trimmingCharacters(in: .whitespaces)
            if !strike.isEmpty, let k = lines.prefix(3).firstIndex(where: { $0.split(separator: " ").map(String.init).contains(strike) }) {
                let f = Self.font(["AvenirNextCondensed-Heavy", "Futura-CondensedExtraBold"], W * 0.26 * min(1, W * 0.94 / max(1, widest)))
                let line = lines[k]
                let a = NSMutableAttributedString(string: line, attributes: [.font: f, .foregroundColor: col])
                let sz = a.size(), pad: CGFloat = 4
                let r = (line as NSString).range(of: strike)
                let pre = NSAttributedString(string: (line as NSString).substring(to: r.location), attributes: [.font: f]).size().width
                let ww = NSAttributedString(string: strike, attributes: [.font: f]).size().width
                let mx = ww * 0.3
                let size = CGSize(width: ceil(sz.width + pad * 2 + mx * 2), height: ceil(sz.height + pad * 2))
                let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
                let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
                    a.draw(at: CGPoint(x: pad + mx, y: pad))
                    let g = ctx.cgContext
                    // linha branca passando por cima da palavra e sobrando dos dois lados
                    g.setStrokeColor(UIColor.white.cgColor); g.setLineWidth(f.pointSize * 0.08); g.setLineCap(.round)
                    g.move(to: CGPoint(x: pad + mx + pre - mx * 0.9, y: pad + sz.height * 0.64)); g.addLine(to: CGPoint(x: pad + mx + pre + ww + mx * 0.9, y: pad + sz.height * 0.4)); g.strokePath()
                }
                b.lines[k] = Img(img: CIImage(cgImage: ui.cgImage!), size: size)
            }
        case "st_titulo":
            let f = Self.font(["Inter-Black", "Inter Black", "AvenirNext-Heavy"], W * 0.085)
            b.lines = [text(c.title.uppercased(), f, col, stroke: UIColor(white: 0.08, alpha: 1), strokeW: W * 0.006, shadow: true)]
            let script = Self.font(["SnellRoundhand-Black", "SnellRoundhand-Bold", "Zapfino"], W * 0.12)
            b.lines.append(text(c.sub.isEmpty ? " " : c.sub, script, col, stroke: UIColor(white: 0.08, alpha: 1), strokeW: W * 0.004, shadow: true))
            b.lines.append(text(c.top.uppercased(), Self.font(["Inter-Black", "Inter Black"], W * 0.1), col, stroke: UIColor(white: 0.08, alpha: 1), strokeW: W * 0.006, shadow: true))
            if !c.tag.isEmpty {
                let s = W * 0.075
                let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
                let ui = UIGraphicsImageRenderer(size: CGSize(width: s, height: s), format: fmt).image { _ in
                    let p = UIBezierPath(ovalIn: CGRect(x: 3, y: 3, width: s - 6, height: s - 6)); p.lineWidth = s * 0.08; col.setStroke(); p.stroke()
                    let a = NSAttributedString(string: c.tag, attributes: [.font: UIFont.systemFont(ofSize: s * 0.55, weight: .heavy), .foregroundColor: col])
                    a.draw(at: CGPoint(x: (s - a.size().width) / 2, y: (s - a.size().height) / 2))
                }
                b.extra = [Img(img: CIImage(cgImage: ui.cgImage!), size: CGSize(width: s, height: s))]
            }
        case "st_recorte", "st_colagem":
            let t = c.title.uppercased()
            if !t.isEmpty {
                let longest = t.split(separator: " ").map(\.count).max() ?? t.count
                let h = min(W * 0.12, W * 0.86 / (CGFloat(max(5, longest)) * 1.06))
                b.letters = Self.ransomLetters(t, height: h, accent: col).map { ui in
                    ui.cgImage.map { Img(img: CIImage(cgImage: $0), size: ui.size) } ?? Img(img: clear.cropped(to: CGRect(x: 0, y: 0, width: h * 0.4, height: 1)), size: CGSize(width: h * 0.4, height: 1))
                }
            }
            if c.kind == "st_colagem" {
                b.doodles = [canvas { g in
                    // bloco de cor e rabiscos pretos
                    col.setFill(); UIBezierPath(rect: CGRect(x: W * 0.55, y: H * 0.2, width: W * 0.42, height: H * 0.26)).fill()
                    UIColor(white: 0.08, alpha: 1).setStroke()
                    let arrow = UIBezierPath(); arrow.lineWidth = W * 0.006; arrow.lineCapStyle = .round
                    arrow.move(to: CGPoint(x: W * 0.62, y: H * 0.24)); arrow.addQuadCurve(to: CGPoint(x: W * 0.74, y: H * 0.36), controlPoint: CGPoint(x: W * 0.72, y: H * 0.25)); arrow.stroke()
                    let head = UIBezierPath(); head.lineWidth = W * 0.006
                    head.move(to: CGPoint(x: W * 0.6, y: H * 0.255)); head.addLine(to: CGPoint(x: W * 0.62, y: H * 0.24)); head.addLine(to: CGPoint(x: W * 0.64, y: H * 0.255)); head.stroke()
                    for (x, y) in [(0.8, 0.3), (0.86, 0.42), (0.7, 0.52)] { Self.asterisk(g, CGPoint(x: W * x, y: H * y), W * 0.022) }
                }]
            }
        case "st_sol":
            if !c.title.isEmpty {
                let f = Self.font(["Baskerville-Italic", "Georgia-Italic"], W * 0.06)
                b.lines = c.title.split(separator: " ").map { text(String($0), f, .white, shadow: true) }
            }
        case "st_faixa":
            b.band = canvas { g in
                g.saveGState()
                g.translateBy(x: W * 0.62, y: H * 0.55); g.rotate(by: -0.42)
                let bw = W * 0.4, bh = H * 1.4
                col.setFill(); UIBezierPath(rect: CGRect(x: -bw / 2, y: -bh / 2, width: bw, height: bh)).fill()
                // texto vertical, de baixo para cima
                g.rotate(by: -.pi / 2)
                let t = c.title.uppercased()
                var f = Self.font(["Inter-Black", "Inter Black", "AvenirNext-Heavy"], bw * 0.36)
                var a = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: Self.contrast(col)])
                if a.size().width > bh * 0.45 { f = Self.font(["Inter-Black", "Inter Black", "AvenirNext-Heavy"], bw * 0.36 * bh * 0.45 / a.size().width); a = NSAttributedString(string: t, attributes: [.font: f, .foregroundColor: Self.contrast(col)]) }
                a.draw(at: CGPoint(x: -a.size().width / 2 + bh * 0.08, y: -a.size().height / 2))
                g.restoreGState()
                if !c.sub.isEmpty {
                    g.saveGState(); g.translateBy(x: W * 0.78, y: H * 0.18); g.rotate(by: 0.32)
                    let s = NSAttributedString(string: c.sub, attributes: [.font: UIFont.systemFont(ofSize: W * 0.035, weight: .heavy).withTraits(.traitItalic), .foregroundColor: col])
                    s.draw(at: CGPoint(x: -s.size().width / 2, y: 0)); g.restoreGState()
                }
            }
        case "st_nuvem":
            let mono = Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.03)
            var words = c.items.isEmpty ? c.title.split(separator: " ").map(String.init) : c.items
            if words.isEmpty { words = ["IDEIA", "RITMO", "ATENÇÃO"] }
            var rnd: UInt64 = 11
            func next() -> Double { rnd = rnd &* 6364136223846793005 &+ 1442695040888963407; return Double(rnd >> 33) / Double(1 << 31) }
            // grade com sorteio leve, para as palavras não se encostarem
            for k in 0..<12 {
                let w = words[k % words.count].uppercased()
                b.extra.append(text(w, mono, k % 3 == 0 ? col : UIColor.white.withAlphaComponent(0.55), kern: W * 0.003))
                let gx = Double(k % 3), gy = Double(k / 3)
                b.scatter.append((CGPoint(x: W * (0.17 + 0.31 * gx + 0.08 * (next() - 0.5)), y: H * (0.3 + 0.15 * gy + 0.05 * (next() - 0.5))), next()))
            }
            if !c.title.isEmpty { b.lines = [text(c.title.uppercased(), Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.032), col, kern: W * 0.006)] }
            b.letters = words.prefix(5).enumerated().map { i, w in text((i == 0 ? "+ " : "  ") + w.uppercased(), Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.032), .white) }
        case "st_contorno":
            if !c.title.isEmpty {
                b.lines = [text(c.title, Self.font(["Noteworthy-Bold", "MarkerFelt-Wide", "ChalkboardSE-Bold"], W * 0.075), col, shadow: false)]
            }
        case "st_serie":
            let f = Self.font(["AvenirNext-Bold", "Montserrat-Bold"], W * 0.042, weight: .bold)
            var parts: [(String, UIColor)] = []
            if !c.highlight.isEmpty { parts.append((c.highlight + " ", col)) }
            parts.append((c.title, .white))
            if !c.icon.isEmpty { parts.append(("  " + c.icon, .white)) }
            b.lines = [pill(parts, f, bg: UIColor.black.withAlphaComponent(0.28), padX: W * 0.025, padY: W * 0.012)]
        case "st_cta":
            let f = Self.font(["AvenirNext-DemiBold", "Montserrat-SemiBold"], W * 0.036, weight: .semibold)
            var parts: [(String, UIColor)] = [("💬 " + (c.title.isEmpty ? "Comenta sua dúvida" : c.title), .white)]
            if !c.sub.isEmpty { parts.append(("   |   ", UIColor.white.withAlphaComponent(0.45))); parts.append(("🔖 " + c.sub, col)) }
            b.lines = [pill(parts, f, bg: UIColor(white: 0.08, alpha: 0.62), padX: W * 0.035, padY: W * 0.016)]
        case "st_hora":
            b.lines = [text(c.title, Self.font(["Montserrat-Medium", "AvenirNext-Medium"], W * 0.03, weight: .medium), UIColor.white.withAlphaComponent(0.85), shadow: true)]
        case "st_capitulo":
            b.lines = [text(c.tag, Self.font(["Montserrat-SemiBold", "AvenirNext-DemiBold"], W * 0.034, weight: .semibold), col, shadow: true),
                       text(c.title.uppercased(), Self.font(["Montserrat-Bold", "AvenirNext-Bold"], W * 0.058, weight: .bold), .white, kern: W * 0.002, shadow: true)]
        case "st_abertura":
            b.lines = [text(c.title, Self.font(["Montserrat-SemiBold", "AvenirNext-DemiBold"], W * 0.07, weight: .semibold), .white, shadow: true)]
            if !c.sub.isEmpty { b.lines.append(text(c.sub, Self.font(["Montserrat-Medium", "AvenirNext-Medium"], W * 0.036, weight: .medium), col, shadow: true)) }
        case "st_fim":
            // texto em até 2 linhas; a palavra depois de "na" ou a última em destaque na cor
            let f = Self.font(["Montserrat-SemiBold", "AvenirNext-DemiBold"], W * 0.058, weight: .semibold)
            let words = c.title.split(separator: " ").map(String.init)
            let hi = c.highlight.isEmpty ? Set<String>() : Set(c.highlight.lowercased().split(separator: " ").map(String.init))
            var lines: [[String]] = [[]]
            for w in words {
                let cand = (lines[lines.count - 1] + [w]).joined(separator: " ")
                if NSAttributedString(string: cand, attributes: [.font: f]).size().width > W * 0.82, !lines[lines.count - 1].isEmpty { lines.append([w]) } else { lines[lines.count - 1].append(w) }
            }
            b.lines = lines.map { ws in
                let a = NSMutableAttributedString()
                for (k, w) in ws.enumerated() {
                    let on = hi.contains(w.lowercased().trimmingCharacters(in: .punctuationCharacters))
                    a.append(NSAttributedString(string: (k > 0 ? " " : "") + w, attributes: [.font: f, .foregroundColor: on ? col : UIColor.white]))
                }
                let sz = a.size(), pad = f.pointSize * 0.3
                let size = CGSize(width: ceil(sz.width + pad * 2), height: ceil(sz.height + pad * 2))
                let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
                let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
                    ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 2), blur: f.pointSize * 0.25, color: UIColor.black.withAlphaComponent(0.7).cgColor)
                    a.draw(at: CGPoint(x: pad, y: pad))
                }
                return Img(img: CIImage(cgImage: ui.cgImage!), size: size)
            }
        case "st_dedo":
            if c.title.isEmpty && (c.icon.isEmpty || c.icon == "robo") {
                b.models = [Fx3D.frames("robo", color: col, size: W * 0.24).compactMap { ui in ui.cgImage.map { Img(img: CIImage(cgImage: $0), size: ui.size) } }]
            }
        case "st_ondas":
            var labels = c.items
            if labels.isEmpty {
                labels = tl.sfx.filter { $0.t >= c.start - 0.2 && $0.t <= c.end }.map { $0.kind.replacingOccurrences(of: "_", with: " ") }
            }
            if labels.isEmpty { labels = ["WHOOSH", "IMPACTO", "POP"] }
            b.extra = labels.prefix(4).map { pill("• " + $0.uppercased(), col) }
        case "st_explosao":
            let syms = ["heart.fill", "bolt.fill", "checkmark.seal.fill", "star.fill", "bubble.left.fill", "clock.fill", "chart.bar.fill", "play.circle.fill",
                        "face.smiling.fill", "camera.fill", "music.note", "flame.fill", "hand.thumbsup.fill", "sparkles"]
            let s = W * 0.12
            for (k, sym) in syms.enumerated() {
                let bg: UIColor = k % 3 == 0 ? col : k % 3 == 1 ? .white : UIColor(white: 0.12, alpha: 1)
                let fg: UIColor = k % 3 == 0 ? Self.contrast(col) : k % 3 == 1 ? col : .white
                let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
                let side = s * 1.3
                let ui = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: fmt).image { ctx in
                    ctx.cgContext.setShadow(offset: CGSize(width: 0, height: s * 0.06), blur: s * 0.12, color: UIColor.black.withAlphaComponent(0.45).cgColor)
                    let r = CGRect(x: (side - s) / 2, y: (side - s) / 2, width: s, height: s)
                    bg.setFill(); (k % 2 == 0 ? UIBezierPath(ovalIn: r) : UIBezierPath(roundedRect: r, cornerRadius: s * 0.26)).fill()
                    ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
                    if let im = UIImage(systemName: sym, withConfiguration: UIImage.SymbolConfiguration(pointSize: s * 0.45, weight: .bold))?.withTintColor(fg, renderingMode: .alwaysOriginal) {
                        im.draw(at: CGPoint(x: (side - im.size.width) / 2, y: (side - im.size.height) / 2))
                    }
                }
                b.extra.append(Img(img: CIImage(cgImage: ui.cgImage!), size: CGSize(width: side, height: side)))
            }
            // objetos 3D de verdade no meio dos ícones
            for (kind, cc) in [("esfera", UIColor.white), ("rosquinha", col), ("cubo", col), ("esfera", UIColor.white)] {
                b.models.append(Fx3D.frames(kind, color: cc, size: W * 0.2).compactMap { ui in ui.cgImage.map { Img(img: CIImage(cgImage: $0), size: ui.size) } })
            }
            var rnd: UInt64 = 5
            func next() -> Double { rnd = rnd &* 6364136223846793005 &+ 1442695040888963407; return Double(rnd >> 33) / Double(1 << 31) }
            for k in 0..<(syms.count + 4) {
                let ang = Double(k) / Double(syms.count + 4) * 2 * .pi + next() * 0.4
                let rad = 0.3 + 0.2 * next()
                b.scatter.append((CGPoint(x: cos(ang) * rad, y: sin(ang) * rad * 1.35), next()))
            }
        default: break
        }
        return b
    }

    private func pill(_ s: String, _ col: UIColor) -> Img {
        let f = Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.026)
        let a = NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: UIColor.white, .kern: W * 0.002])
        let sz = a.size()
        let size = CGSize(width: ceil(sz.width + W * 0.05), height: ceil(sz.height + W * 0.025))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
            let p = UIBezierPath(roundedRect: CGRect(origin: .zero, size: size).insetBy(dx: 2, dy: 2), cornerRadius: size.height / 2)
            UIColor(white: 0.06, alpha: 0.85).setFill(); p.fill(); p.lineWidth = 3; col.setStroke(); p.stroke()
            a.draw(at: CGPoint(x: (size.width - sz.width) / 2, y: (size.height - sz.height) / 2))
        }
        return Img(img: CIImage(cgImage: ui.cgImage!), size: size)
    }

    static func asterisk(_ g: CGContext, _ c: CGPoint, _ r: CGFloat) {
        let p = UIBezierPath(); p.lineWidth = r * 0.28; p.lineCapStyle = .round
        for k in 0..<3 {
            let a = CGFloat(k) * .pi / 3
            p.move(to: CGPoint(x: c.x - cos(a) * r, y: c.y - sin(a) * r)); p.addLine(to: CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r))
        }
        p.stroke()
    }

    // MARK: visão (rosto, corpo e mão)

    private func small(_ img: CIImage) -> CIImage { img.cropped(to: frame).transformed(by: CGAffineTransform(scaleX: 0.5, y: 0.5)) }
    private func personMask(_ img: CIImage) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(ciImage: img.cropped(to: frame), options: [:]).perform([req])
        guard let mb = req.results?.first?.pixelBuffer else { return nil }
        let m = CIImage(cvPixelBuffer: mb)
        return m.transformed(by: CGAffineTransform(scaleX: W / m.extent.width, y: H / m.extent.height)).applyingGaussianBlur(sigma: 1.5).cropped(to: frame)
    }
    private func face(_ img: CIImage, landmarks: Bool) -> VNFaceObservation? {
        let req: VNImageBasedRequest = landmarks ? VNDetectFaceLandmarksRequest() : VNDetectFaceRectanglesRequest()
        try? VNImageRequestHandler(ciImage: small(img), options: [:]).perform([req])
        return (req.results as? [VNFaceObservation])?.max { $0.boundingBox.width < $1.boundingBox.width }
    }
    /// ponto normalizado do Vision (origem embaixo) → coordenadas do UIKit no quadro
    private func ui(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * W, y: (1 - p.y) * H) }
    private func faceRectUI(_ img: CIImage) -> CGRect? {
        guard let f = face(img, landmarks: false) else { return lastFace }
        let b = f.boundingBox
        let r = CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H)
        if let l = lastFace { lastFace = CGRect(x: l.minX * 0.6 + r.minX * 0.4, y: l.minY * 0.6 + r.minY * 0.4, width: l.width * 0.6 + r.width * 0.4, height: l.height * 0.6 + r.height * 0.4) } else { lastFace = r }
        return lastFace
    }

    // MARK: quadro

    /// várias camadas podem estar ativas ao mesmo tempo (ex.: visual + relógio + capítulo); o visual vem primeiro
    static func layerOrder(_ k: String) -> Int { ["st_look": 0, "st_borrado": 1, "st_il": 2][k] ?? 3 }

    /// pílula com texto em duas cores (selo da série, chamada final)
    private func pill(_ parts: [(String, UIColor)], _ f: UIFont, bg: UIColor, padX: CGFloat, padY: CGFloat) -> Img {
        let a = NSMutableAttributedString()
        for (s, c) in parts { a.append(NSAttributedString(string: s, attributes: [.font: f, .foregroundColor: c, .kern: f.pointSize * 0.02])) }
        let sz = a.size()
        let size = CGSize(width: ceil(sz.width + padX * 2), height: ceil(sz.height + padY * 2))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            bg.setFill(); UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: size.height * 0.3).fill()
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
            a.draw(at: CGPoint(x: padX, y: padY))
        }
        return Img(img: CIImage(cgImage: ui.cgImage!), size: size)
    }

    func apply(_ img0: CIImage, t: Double) -> CIImage {
        let act = built.filter { t >= $0.card.start && t < $0.card.end }
            .sorted { Self.layerOrder($0.card.kind) < Self.layerOrder($1.card.kind) }
        var o = img0
        for b in act { o = applyOne(b, o, t: t) }
        return o
    }

    private func applyOne(_ b: Built, _ img0: CIImage, t: Double) -> CIImage {
        let img = img0.cropped(to: frame)
        let c = b.card, col = b.color
        let u = t - c.start, left = c.end - t
        let e = Self.ease(u / 0.35) * min(1, left / 0.3)
        guard e > 0.002 else { return img }
        let out: (Double) -> Double = { _ in min(1, left / 0.3) }

        switch c.kind {
        case "st_dolly":
            let k = (u / max(0.5, c.end - c.start))
            let s = 1 + 0.22 * CGFloat(k * k * (3 - 2 * k))
            let cy = H * 0.6
            return img.clampedToExtent().transformed(by: CGAffineTransform(translationX: -W / 2, y: -cy).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: W / 2, y: cy))).cropped(to: frame)

        case "st_atras":
            guard let mask = personMask(img) else { return img }
            let g = gray(img, 0.95 * e)
            let person = g.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
            var layer = g
            let total = CGFloat(b.lines.count)
            for (k, l) in b.lines.enumerated() {
                let a = Self.ease((u - 0.08 - Double(k) * 0.14) / 0.35)
                guard a > 0 else { continue }
                let dir: CGFloat = k % 2 == 0 ? -1 : 1
                let y = H * 0.56 + (total / 2 - CGFloat(k) - 0.5) * l.size.height * 0.8
                let x = W / 2 + dir * W * 0.7 * CGFloat(1 - a)
                layer = alpha(place(l, center: CGPoint(x: x, y: y), scale: 1.08 - 0.08 * CGFloat(a), rotate: 0.13), out(0)).composited(over: layer)
            }
            return person.composited(over: layer).cropped(to: frame)

        case "st_titulo":
            var o = img
            let ys: [CGFloat] = [H * 0.42, H * 0.355, H * 0.29]
            for (k, l) in b.lines.enumerated() {
                let a = Self.spring((u - Double(k) * 0.25) / 0.45)
                guard u - Double(k) * 0.25 > 0 else { continue }
                var x = W / 2
                if k == 0, !b.extra.isEmpty { x -= b.extra[0].size.width * 0.6 }
                o = alpha(place(l, center: CGPoint(x: x, y: ys[k]), scale: CGFloat(max(0.01, a))), out(0)).composited(over: o)
                if k == 0, let badge = b.extra.first {
                    let ab = Self.spring((u - 0.15) / 0.4)
                    if u > 0.15 { o = alpha(place(badge, center: CGPoint(x: x + l.size.width / 2 + badge.size.width * 0.55, y: ys[0]), scale: CGFloat(max(0.01, ab)), rotate: CGFloat(1 - ab)), out(0)).composited(over: o) }
                }
            }
            return o.cropped(to: frame)

        case "st_recorte":
            return letters(b, over: img, u: u, out: out(0), y: H * 0.3)

        case "st_colagem":
            guard let mask = personMask(img) else { return img }
            let paper = CIImage(color: CIColor(red: 0.94, green: 0.9, blue: 0.82)).cropped(to: frame)
            var back = paper
            if let d = b.doodles.first { back = d.composited(over: back) }
            // borda branca de recorte em volta da pessoa
            let dil = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: W * 0.012]).cropped(to: frame)
            let white = CIImage(color: .white).cropped(to: frame).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: dil])
            let person = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
            let collage = person.composited(over: white.composited(over: back))
            let mixed = alpha(collage, e).composited(over: img)
            return letters(b, over: mixed, u: u - 0.3, out: out(0), y: H * 0.26)

        case "st_sol":
            guard let mask = personMask(img) else { return img }
            let g = gray(img, e)
            let fr = faceRectUI(img) ?? CGRect(x: W * 0.35, y: H * 0.25, width: W * 0.3, height: W * 0.35)
            let center = CGPoint(x: fr.midX, y: H - fr.midY)
            let r = max(fr.width, fr.height) * 1.25 * CGFloat(0.85 + 0.15 * Self.ease(u / 0.6))
            let cc = CIColor(color: col)
            let sun = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(cgPoint: center), "inputRadius0": r * 0.97, "inputRadius1": r * 1.03,
                                                                      "inputColor0": CIColor(red: cc.red, green: cc.green, blue: cc.blue, alpha: 0.95 * e),
                                                                      "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!.cropped(to: frame)
            let person = g.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
            var o = person.composited(over: sun.composited(over: g))
            // texto pequeno serifado, palavra a palavra
            var x0 = W / 2 - b.lines.reduce(0) { $0 + $1.size.width * 0.82 } / 2
            for (k, l) in b.lines.enumerated() {
                let a = Self.ease((u - 0.4 - Double(k) * 0.3) / 0.4)
                if a > 0 { o = alpha(place(l, center: CGPoint(x: x0 + l.size.width * 0.41, y: H * 0.2 + CGFloat(1 - a) * 12)), a * out(0)).composited(over: o) }
                x0 += l.size.width * 0.82
            }
            return o.cropped(to: frame)

        case "st_faixa":
            guard let band = b.band else { return img }
            let mask = personMask(img)
            let k = Self.ease(u / 0.45)
            let moved = band.transformed(by: CGAffineTransform(translationX: -W * 1.1 * CGFloat(1 - k), y: -H * 0.5 * CGFloat(1 - k)))
            var o = alpha(moved, out(0)).composited(over: img)
            if let mask { o = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask]).composited(over: o) }
            return o.cropped(to: frame)

        case "st_nuvem":
            let mask = personMask(img)
            var layer = img
            for (k, w) in b.extra.enumerated() {
                let (p, r) = b.scatter[k]
                let a = Self.ease((u - r * 0.8) / 0.4) * out(0)
                guard a > 0 else { continue }
                layer = alpha(place(w, center: CGPoint(x: p.x, y: p.y + CGFloat(u * 12))), a * 0.95).composited(over: layer)
            }
            if let v = b.lines.first {
                let a = Self.ease((u - 0.2) / 0.5)
                layer = alpha(place(v, center: CGPoint(x: W - v.size.height * 0.9, y: H * 0.62), rotate: -.pi / 2), a * out(0)).composited(over: layer)
            }
            if let mask { layer = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask]).composited(over: layer) }
            for (k, l) in b.letters.enumerated() {
                let a = Self.ease((u - 0.3 - Double(k) * 0.12) / 0.3)
                if a > 0 { layer = alpha(place(l, center: CGPoint(x: W * 0.06 + l.size.width / 2, y: H * 0.2 - CGFloat(k) * l.size.height * 0.95)), a * out(0)).composited(over: layer) }
            }
            return layer.cropped(to: frame)

        case "st_contorno":
            guard let mask = personMask(img) else { return img }
            let g = gray(img, 0.9 * e)
            let step = Int(u / 0.12)
            let jx = CGFloat((step * 37) % 7 - 3) * W * 0.0015, jy = CGFloat((step * 53) % 7 - 3) * W * 0.0015
            let dil = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: W * 0.022])
            let inner = mask.applyingFilter("CIMorphologyMaximum", parameters: [kCIInputRadiusKey: W * 0.014])
            let ring = dil.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: inner]).cropped(to: frame)
            let ringM = inner.applyingFilter("CISubtractBlendMode", parameters: [kCIInputBackgroundImageKey: dil]).cropped(to: frame)
            let lineMask = ring.applyingFilter("CIMaximumCompositing", parameters: [kCIInputBackgroundImageKey: ringM])
            let line = CIImage(color: CIColor(color: col)).cropped(to: frame).applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: lineMask])
                .transformed(by: CGAffineTransform(translationX: jx + W * 0.012, y: jy - W * 0.008))
            var o = alpha(line, Self.ease(u / 0.5) * out(0)).composited(over: g)
            let fr = faceRectUI(img)
            let doodles = canvas { gc in
                col.setStroke()
                gc.translateBy(x: jx, y: jy)
                if let fr {
                    // coroa rabiscada em cima da cabeça
                    let cw = fr.width * 0.8, cx = fr.midX, top = fr.minY - fr.height * 0.35
                    let p = UIBezierPath(); p.lineWidth = W * 0.007; p.lineJoinStyle = .round; p.lineCapStyle = .round
                    p.move(to: CGPoint(x: cx - cw / 2, y: top + cw * 0.3))
                    p.addLine(to: CGPoint(x: cx - cw / 2 + cw * 0.05, y: top))
                    p.addLine(to: CGPoint(x: cx - cw * 0.2, y: top + cw * 0.15)); p.addLine(to: CGPoint(x: cx, y: top - cw * 0.08))
                    p.addLine(to: CGPoint(x: cx + cw * 0.2, y: top + cw * 0.15)); p.addLine(to: CGPoint(x: cx + cw / 2 - cw * 0.05, y: top))
                    p.addLine(to: CGPoint(x: cx + cw / 2, y: top + cw * 0.3)); p.close(); p.stroke()
                }
                // rabisco embaixo à esquerda
                let s = UIBezierPath(); s.lineWidth = W * 0.006; s.lineCapStyle = .round
                s.move(to: CGPoint(x: W * 0.08, y: H * 0.86))
                for k in 0..<5 { s.addLine(to: CGPoint(x: W * (0.1 + 0.035 * Double(k)), y: H * (k % 2 == 0 ? 0.82 : 0.86))) }
                s.stroke()
                UIColor.white.setStroke()
                for (x, y) in [(0.82, 0.3), (0.88, 0.45), (0.78, 0.55)] { Self.asterisk(gc, CGPoint(x: W * x, y: H * y), W * 0.02) }
            }
            o = alpha(doodles, Self.ease((u - 0.2) / 0.4) * out(0)).composited(over: o)
            if let tx = b.lines.first {
                let a = Self.ease((u - 0.4) / 0.4)
                o = alpha(place(tx, center: CGPoint(x: W * 0.3, y: H * 0.42), rotate: 0.22), a * out(0)).composited(over: o)
            }
            return o.cropped(to: frame)

        case "st_rosto":
            guard let f = face(img, landmarks: true) else { return img }
            let bb = f.boundingBox
            let r = CGRect(x: bb.minX * W, y: (1 - bb.maxY) * H, width: bb.width * W, height: bb.height * H).insetBy(dx: -bb.width * W * 0.18, dy: -bb.height * H * 0.2)
            let pct = min(100, Int(u / 1.6 * 100))
            let lay = canvas { g in
                col.setStroke(); col.setFill()
                // cantoneiras de mira
                let k = r.width * 0.16
                let p = UIBezierPath(); p.lineWidth = W * 0.004
                for (cx, cy, dx, dy) in [(r.minX, r.minY, 1.0, 1.0), (r.maxX, r.minY, -1.0, 1.0), (r.minX, r.maxY, 1.0, -1.0), (r.maxX, r.maxY, -1.0, -1.0)] {
                    p.move(to: CGPoint(x: cx + k * dx, y: cy)); p.addLine(to: CGPoint(x: cx, y: cy)); p.addLine(to: CGPoint(x: cx, y: cy + k * dy))
                }
                p.stroke()
                // pontos do rosto
                if let lm = f.landmarks?.allPoints {
                    let pts = lm.pointsInImage(imageSize: CGSize(width: W, height: H))
                    for (i, q) in pts.enumerated() where Double(i) / Double(pts.count) < u / 1.2 {
                        let d = W * 0.006
                        UIBezierPath(ovalIn: CGRect(x: q.x - d / 2, y: H - q.y - d / 2, width: d, height: d)).fill()
                    }
                }
                // anéis nos olhos
                for pupil in [f.landmarks?.leftPupil, f.landmarks?.rightPupil] {
                    guard let q = pupil?.pointsInImage(imageSize: CGSize(width: W, height: H)).first else { continue }
                    let ctr = CGPoint(x: q.x, y: H - q.y)
                    for (i, rr) in [0.09, 0.065, 0.04].enumerated() {
                        let ring = UIBezierPath(arcCenter: ctr, radius: r.width * CGFloat(rr), startAngle: CGFloat(u * (i % 2 == 0 ? 2 : -3)), endAngle: CGFloat(u * (i % 2 == 0 ? 2 : -3)) + .pi * 1.6, clockwise: true)
                        ring.lineWidth = W * 0.003; ring.stroke()
                    }
                }
                // régua graduada que corre com o giro da cabeça
                let yawDeg = (f.yaw?.doubleValue ?? 0) * 180 / .pi
                let rulerY = r.minY + r.height * 0.18
                UIColor.white.withAlphaComponent(0.8).setStroke()
                for tick in stride(from: -20, through: 60, by: 5) {
                    let x = r.midX + CGFloat(Double(tick) - 20 - yawDeg) * r.width * 0.012
                    guard x > r.minX - r.width * 0.3, x < r.maxX + r.width * 0.3 else { continue }
                    let tl = UIBezierPath(); tl.lineWidth = 2
                    tl.move(to: CGPoint(x: x, y: rulerY)); tl.addLine(to: CGPoint(x: x, y: rulerY - (tick % 10 == 0 ? W * 0.02 : W * 0.01))); tl.stroke()
                    if tick % 10 == 0, tick > 0 {
                        NSAttributedString(string: "\(tick)", attributes: [.font: Self.font(["Menlo-Bold"], W * 0.02), .foregroundColor: UIColor.white]).draw(at: CGPoint(x: x - W * 0.012, y: rulerY - W * 0.05))
                    }
                }
                // cristais girando em volta
                for k in 0..<4 {
                    let ang = u * 0.9 + Double(k) * .pi / 2
                    let cx = r.midX + CGFloat(cos(ang)) * r.width * 0.85, cy = r.midY + CGFloat(sin(ang)) * r.height * 0.55
                    let spin = CGFloat(abs(cos(u * 2.5 + Double(k)))) * 0.8 + 0.2
                    let hh = W * 0.035, ww = W * 0.02 * spin
                    let d = UIBezierPath()
                    d.move(to: CGPoint(x: cx, y: cy - hh)); d.addLine(to: CGPoint(x: cx + ww, y: cy)); d.addLine(to: CGPoint(x: cx, y: cy + hh)); d.addLine(to: CGPoint(x: cx - ww, y: cy)); d.close()
                    d.move(to: CGPoint(x: cx - ww, y: cy)); d.addLine(to: CGPoint(x: cx + ww, y: cy))
                    d.lineWidth = 2; UIColor.white.withAlphaComponent(0.85).setStroke(); d.stroke()
                    col.withAlphaComponent(0.25).setFill(); d.fill()
                }
                col.setStroke(); col.setFill()
                let mono = Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.03)
                NSAttributedString(string: "RASTREAMENTO FACIAL\n▸ VARRENDO \(String(format: "%03d", pct))%", attributes: [.font: mono, .foregroundColor: col, .kern: W * 0.002])
                    .draw(at: CGPoint(x: r.minX, y: r.minY - W * 0.1))
                // painel com os ângulos da cabeça
                let deg: (NSNumber?) -> String = { n in String(format: "%+.1f°", (n?.doubleValue ?? 0) * 180 / .pi) }
                let panel = "ROSTO AO VIVO\nYAW   \(deg(f.yaw))\nPITCH \(deg(f.pitch))\nROLL  \(deg(f.roll))"
                let pa = NSAttributedString(string: panel, attributes: [.font: Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.024), .foregroundColor: UIColor.white])
                let pr = CGRect(x: min(W - pa.size().width - W * 0.08, r.maxX + W * 0.02), y: r.minY, width: pa.size().width + W * 0.04, height: pa.size().height + W * 0.03)
                UIColor(white: 0.05, alpha: 0.6).setFill(); UIBezierPath(roundedRect: pr, cornerRadius: W * 0.015).fill()
                col.setStroke(); let pb = UIBezierPath(roundedRect: pr, cornerRadius: W * 0.015); pb.lineWidth = 2; pb.stroke()
                pa.draw(at: CGPoint(x: pr.minX + W * 0.02, y: pr.minY + W * 0.015))
            }
            return alpha(lay, e).composited(over: img).cropped(to: frame)

        case "st_corpo":
            let body = VNDetectHumanBodyPoseRequest()
            let hand = VNDetectHumanHandPoseRequest(); hand.maximumHandCount = 1
            try? VNImageRequestHandler(ciImage: small(img), options: [:]).perform([body, hand])
            let bp = body.results?.first, hp = hand.results?.first
            guard bp != nil || hp != nil else { return img }
            let lay = canvas { g in
                col.setStroke(); col.setFill()
                let lw = W * 0.006
                var n = 0
                if let bp, let pts = try? bp.recognizedPoints(.all) {
                    let pairs: [(VNHumanBodyPoseObservation.JointName, VNHumanBodyPoseObservation.JointName)] = [(.neck, .leftShoulder), (.neck, .rightShoulder), (.leftShoulder, .leftElbow), (.leftElbow, .leftWrist), (.rightShoulder, .rightElbow), (.rightElbow, .rightWrist),
                                           (.neck, .root), (.root, .leftHip), (.root, .rightHip), (.leftHip, .leftKnee), (.leftKnee, .leftAnkle), (.rightHip, .rightKnee), (.rightKnee, .rightAnkle), (.neck, .nose)]
                    for (a, z) in pairs {
                        guard let p1 = pts[a], let p2 = pts[z], p1.confidence > 0.3, p2.confidence > 0.3 else { continue }
                        let l = UIBezierPath(); l.lineWidth = lw; l.lineCapStyle = .round
                        l.move(to: ui(p1.location)); l.addLine(to: ui(p2.location)); l.stroke()
                    }
                    for (_, p) in pts where p.confidence > 0.3 {
                        n += 1
                        let q = ui(p.location), d = W * 0.016
                        UIBezierPath(ovalIn: CGRect(x: q.x - d / 2, y: q.y - d / 2, width: d, height: d)).fill()
                    }
                    if let s = pts[.leftShoulder], s.confidence > 0.3 {
                        let q = ui(s.location)
                        NSAttributedString(string: "CORPO\n\(n) ARTICULAÇÕES", attributes: [.font: Self.font(["Menlo-Bold"], W * 0.026), .foregroundColor: col])
                            .draw(at: CGPoint(x: min(W * 0.75, q.x + W * 0.05), y: q.y - W * 0.08))
                    }
                }
                if let hp, let pts = try? hp.recognizedPoints(.all) {
                    let chains: [[VNHumanHandPoseObservation.JointName]] = [[.wrist, .thumbCMC, .thumbMP, .thumbIP, .thumbTip], [.wrist, .indexMCP, .indexPIP, .indexDIP, .indexTip],
                                          [.wrist, .middleMCP, .middlePIP, .middleDIP, .middleTip], [.wrist, .ringMCP, .ringPIP, .ringDIP, .ringTip],
                                          [.wrist, .littleMCP, .littlePIP, .littleDIP, .littleTip]]
                    UIColor.white.setStroke()
                    for ch in chains {
                        let l = UIBezierPath(); l.lineWidth = lw * 0.6
                        var first = true
                        for j in ch { guard let p = pts[j], p.confidence > 0.3 else { continue }; if first { l.move(to: ui(p.location)); first = false } else { l.addLine(to: ui(p.location)) } }
                        l.stroke()
                    }
                    for (_, p) in pts where p.confidence > 0.3 { let q = ui(p.location), d = W * 0.01; UIBezierPath(ovalIn: CGRect(x: q.x - d / 2, y: q.y - d / 2, width: d, height: d)).fill() }
                    if let w = pts[.wrist], w.confidence > 0.3 {
                        let q = ui(w.location)
                        NSAttributedString(string: "MÃO\n21 PONTOS", attributes: [.font: Self.font(["Menlo-Bold"], W * 0.026), .foregroundColor: col])
                            .draw(at: CGPoint(x: max(W * 0.04, q.x - W * 0.3), y: q.y))
                    }
                }
            }
            return alpha(lay, e).composited(over: img).cropped(to: frame)

        case "st_dedo":
            let robot = c.title.isEmpty && (c.icon.isEmpty || c.icon == "robo")
            let hand = VNDetectHumanHandPoseRequest(); hand.maximumHandCount = 1
            try? VNImageRequestHandler(ciImage: small(img), options: [:]).perform([hand])
            if let p = try? hand.results?.first?.recognizedPoint(.indexTip), p.confidence > 0.3 {
                let q = ui(p.location)
                lastTip = lastTip.map { CGPoint(x: $0.x * 0.4 + q.x * 0.6, y: $0.y * 0.4 + q.y * 0.6) } ?? q
            }
            guard let tip = lastTip else { return img }
            let bob = CGFloat(sin(u * 5)) * W * 0.008
            let s = W * 0.16
            if robot, let frames = b.models.first, !frames.isEmpty {
                let fr = frames[Int(u * 8) % frames.count]
                let ctr = CGPoint(x: tip.x, y: H - (tip.y - s * 0.85 + bob))
                var o = alpha(place(fr, center: ctr), e).composited(over: img)
                let notes = canvas { _ in
                    for k in 0..<3 {
                        let ph = (u * 0.8 + Double(k) * 0.33).truncatingRemainder(dividingBy: 1)
                        let pt = CGPoint(x: tip.x + W * 0.1 + CGFloat(k) * W * 0.03, y: tip.y - s * 1.1 - CGFloat(ph) * W * 0.15)
                        if let im = UIImage(systemName: k % 2 == 0 ? "music.note" : "music.quarternote.3", withConfiguration: UIImage.SymbolConfiguration(pointSize: W * 0.04, weight: .bold))?
                            .withTintColor(UIColor.white.withAlphaComponent(CGFloat(1 - ph)), renderingMode: .alwaysOriginal) { im.draw(at: pt) }
                    }
                    NSAttributedString(string: "PONTA DO DEDO\n▸ TOCANDO", attributes: [.font: Self.font(["Menlo-Bold"], W * 0.024), .foregroundColor: col])
                        .draw(at: CGPoint(x: max(W * 0.04, tip.x - W * 0.42), y: tip.y - s * 0.9))
                }
                o = alpha(notes, e).composited(over: o)
                let tag = pill("SFX · EDITTO", col)
                o = alpha(place(tag, center: CGPoint(x: min(W - tag.size.width / 2 - 8, tip.x + W * 0.22), y: H - (tip.y - s * 0.4))), e).composited(over: o)
                return o.cropped(to: frame)
            }
            let lay = canvas { g in
                let ctr = CGPoint(x: tip.x, y: tip.y - s * 0.75 + bob)
                g.setShadow(offset: CGSize(width: 0, height: s * 0.06), blur: s * 0.2, color: col.withAlphaComponent(0.7).cgColor)
                let t = c.title.trimmingCharacters(in: .whitespaces)
                if let ch = t.first, ch.unicodeScalars.first?.properties.isEmojiPresentation == true {
                    let a = NSAttributedString(string: String(ch), attributes: [.font: UIFont.systemFont(ofSize: s * 0.9)])
                    a.draw(at: CGPoint(x: ctr.x - a.size().width / 2, y: ctr.y - a.size().height / 2))
                } else {
                    col.setFill()
                    UIBezierPath(roundedRect: CGRect(x: ctr.x - s / 2, y: ctr.y - s / 2, width: s, height: s), cornerRadius: s * 0.28).fill()
                    g.setShadow(offset: .zero, blur: 0, color: nil)
                    if let im = UIImage(systemName: c.icon.isEmpty ? "star.fill" : c.icon, withConfiguration: UIImage.SymbolConfiguration(pointSize: s * 0.45, weight: .bold))?
                        .withTintColor(Self.contrast(col), renderingMode: .alwaysOriginal) {
                        im.draw(at: CGPoint(x: ctr.x - im.size.width / 2, y: ctr.y - im.size.height / 2))
                    }
                }
                g.setShadow(offset: .zero, blur: 0, color: nil)
                NSAttributedString(string: "PONTA DO DEDO\n▸ TOCANDO", attributes: [.font: Self.font(["Menlo-Bold"], W * 0.024), .foregroundColor: col])
                    .draw(at: CGPoint(x: max(W * 0.04, tip.x - W * 0.42), y: tip.y - s * 0.9))
            }
            return alpha(lay, e).composited(over: img).cropped(to: frame)

        case "st_ondas":
            // as ondas enrolam no corpo: a parte de cima passa por trás de você, a de baixo pela frente
            let mask = personMask(img)
            func waves(_ behind: Bool) -> CIImage {
                canvas { _ in
                    for k in 0..<b.extra.count {
                        let a = Self.ease((u - Double(k) * 0.35) / 0.6)
                        guard a > 0 else { continue }
                        let ctr = CGPoint(x: W / 2, y: H * 0.5)
                        let rad = W * (0.32 + 0.07 * CGFloat(k))
                        let a0 = Double.pi * (k % 2 == 0 ? 1.05 : 1.95), span = Double.pi * 0.75 * a
                        let bars = 46
                        col.withAlphaComponent(0.95).setStroke()
                        for i in 0..<Int(Double(bars) * a) {
                            let ang = a0 + (k % 2 == 0 ? 1 : -1) * span * Double(i) / Double(bars)
                            let isBack = (i / 8) % 2 == 0
                            guard isBack == behind else { continue }
                            let amp = W * 0.035 * CGFloat(0.35 + 0.65 * abs(sin(Double(i) * 0.7 + u * 9 + Double(k))))
                            let dir = CGPoint(x: cos(ang), y: sin(ang) * 0.55)
                            let l = UIBezierPath(); l.lineWidth = W * 0.004; l.lineCapStyle = .round
                            l.move(to: CGPoint(x: ctr.x + dir.x * (rad - amp), y: ctr.y + dir.y * (rad - amp)))
                            l.addLine(to: CGPoint(x: ctr.x + dir.x * (rad + amp), y: ctr.y + dir.y * (rad + amp))); l.stroke()
                        }
                    }
                }
            }
            var o = alpha(waves(true), out(0)).composited(over: img)
            if let mask { o = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask]).composited(over: o) }
            o = alpha(waves(false), out(0)).composited(over: o)
            for (k, p) in b.extra.enumerated() {
                let a = Self.ease((u - Double(k) * 0.35 - 0.4) / 0.3)
                guard a > 0 else { continue }
                let rad = W * (0.32 + 0.07 * CGFloat(k))
                let ang = Double.pi * (k % 2 == 0 ? 1.05 : 1.95) + (k % 2 == 0 ? 1 : -1) * Double.pi * 0.75
                let ux = W / 2 + CGFloat(cos(ang)) * rad, uy = H * 0.5 + CGFloat(sin(ang)) * rad * 0.55
                let x = min(W - p.size.width / 2 - 8, max(p.size.width / 2 + 8, ux))
                o = alpha(place(p, center: CGPoint(x: x, y: H - uy), scale: 0.8 + 0.2 * CGFloat(a)), a * out(0)).composited(over: o)
                if k == 0 {
                    // engrenagem girando ao lado da primeira etiqueta
                    let gear = canvas { _ in
                        if let im = UIImage(systemName: "gearshape.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: W * 0.06, weight: .bold))?.withTintColor(col, renderingMode: .alwaysOriginal) {
                            im.draw(at: .zero)
                        }
                    }.cropped(to: CGRect(x: 0, y: H - W * 0.09, width: W * 0.09, height: W * 0.09))
                    let gi = Img(img: gear.transformed(by: CGAffineTransform(translationX: 0, y: -(H - W * 0.09))), size: CGSize(width: W * 0.09, height: W * 0.09))
                    let gx = x > W / 2 ? x - p.size.width / 2 - W * 0.06 : x + p.size.width / 2 + W * 0.06
                    o = alpha(place(gi, center: CGPoint(x: gx, y: H - uy), rotate: CGFloat(u * 3)), a * out(0)).composited(over: o)
                }
            }
            return o.cropped(to: frame)

        case "st_explosao":
            let mask = personMask(img)
            let person = mask.map { img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: $0]) }
            var behind = img, front = clear
            let ctr = CGPoint(x: W / 2, y: H * 0.45)
            for (k, ic) in b.extra.enumerated() {
                let (dir, r) = b.scatter[k]
                let a = Self.spring((u - Double(k) * 0.05) / 0.6)
                guard u - Double(k) * 0.05 > 0 else { continue }
                let p = CGPoint(x: ctr.x + dir.x * W * CGFloat(a), y: ctr.y + dir.y * W * CGFloat(a) + CGFloat(sin(u * 2 + r * 6)) * W * 0.01)
                let im = alpha(place(ic, center: p, scale: CGFloat(max(0.05, min(1.1, a))), rotate: CGFloat((r - 0.5) * 0.6 + sin(u + r * 4) * 0.08)), out(0))
                if k % 2 == 0 { behind = im.composited(over: behind) } else { front = im.composited(over: front) }
            }
            for (m, frames) in b.models.enumerated() where !frames.isEmpty {
                let k = b.extra.count + m
                let (dir, r) = b.scatter[k]
                guard u - Double(k) * 0.05 > 0 else { continue }
                let a = Self.spring((u - Double(k) * 0.05) / 0.6)
                let fr = frames[Int(u * 10 + r * 16) % frames.count]
                let p = CGPoint(x: ctr.x + dir.x * W * CGFloat(a), y: ctr.y + dir.y * W * CGFloat(a))
                let im = alpha(place(fr, center: p, scale: CGFloat(max(0.05, min(1.1, a)))), out(0))
                if m % 2 == 0 { behind = im.composited(over: behind) } else { front = im.composited(over: front) }
            }
            let count = min(b.extra.count + b.models.count, Int(u / 0.05))
            let counter = text("+ ELEMENTOS ×\(count * 3)", Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.03), .white, kern: W * 0.003)
            var o = behind
            if let person { o = person.composited(over: o) }
            o = front.composited(over: o)
            o = alpha(place(counter, center: CGPoint(x: W * 0.06 + counter.size.width / 2, y: H * 0.86)), e).composited(over: o)
            return o.cropped(to: frame)

        case "st_look":
            // visual de documentário: menos saturado, levemente quente e com vinheta forte
            let base = img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 0.7, kCIInputContrastKey: 1.06, kCIInputBrightnessKey: -0.02])
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6000, y: 0)])
                .applyingFilter("CIVignetteEffect", parameters: [kCIInputCenterKey: CIVector(x: W / 2, y: H / 2), kCIInputRadiusKey: H * 0.62, kCIInputIntensityKey: 0.85, "inputFalloff": 0.55])
                .cropped(to: frame)
            return base

        case "st_serie":
            guard let l = b.lines.first else { return img }
            let a = Self.ease(u / 0.45) * min(1, left / 0.45)
            return alpha(place(l, center: CGPoint(x: W * 0.045 + l.size.width / 2 - CGFloat(1 - a) * 30, y: H * 0.912)), a).composited(over: img).cropped(to: frame)

        case "st_cta":
            guard let l = b.lines.first else { return img }
            let a = Self.ease(u / 0.5) * min(1, left / 0.3)
            let s = 0.9 + 0.1 * CGFloat(Self.spring(u / 0.6))
            return alpha(place(l, center: CGPoint(x: W / 2, y: H * 0.29 - CGFloat(1 - a) * 20), scale: s), a).composited(over: img).cropped(to: frame)

        case "st_maos":
            return handCam.apply(img, t: t).cropped(to: frame)

        case "st_borrado":
            // a visão embaça: desfoque entra rápido, segura e sai
            let k = Self.ease(u / 0.3) * min(1, left / 0.35)
            let blur = img.clampedToExtent().applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: W * 0.022 * CGFloat(k)]).cropped(to: frame)
            return blur

        case "st_il":
            let a = Self.ease(u / 0.25) * min(1, left / 0.25)
            let dur = c.end - c.start
            let lay = canvas { g in Illustration.draw(c.icon, g, W: W, H: H, u: u, dur: dur, col: col) }
            return alpha(lay, a).composited(over: img).cropped(to: frame)

        case "st_hora":
            guard let l = b.lines.first else { return img }
            let a = Self.ease(u / 0.4) * min(1, left / 0.2)
            return alpha(place(l, center: CGPoint(x: W * 0.93 - l.size.width / 2, y: H * 0.915)), a).composited(over: img).cropped(to: frame)

        case "st_capitulo":
            guard b.lines.count == 2 else { return img }
            let a = Self.ease(u / 0.45) * min(1, left / 0.4)
            let x0 = W * 0.07
            let num = b.lines[0], tit = b.lines[1]
            var o = alpha(place(num, center: CGPoint(x: x0 + num.size.width / 2 + CGFloat(1 - a) * -20, y: H * 0.91)), a).composited(over: img)
            o = alpha(place(tit, center: CGPoint(x: x0 + tit.size.width / 2 + CGFloat(1 - a) * -30, y: H * 0.91 - num.size.height * 0.85)), a).composited(over: o)
            // linha embaixo crescendo
            let lw = W * 0.1 * CGFloat(Self.ease((u - 0.2) / 0.5))
            if lw > 1 {
                let line = CIImage(color: CIColor(color: col)).cropped(to: CGRect(x: x0 + W * 0.012, y: H * 0.91 - num.size.height * 0.85 - tit.size.height * 0.48, width: lw, height: W * 0.005))
                o = alpha(line, a).composited(over: o)
            }
            return o.cropped(to: frame)

        case "st_abertura":
            var o = img
            for (k, l) in b.lines.enumerated() {
                let a = Self.ease((u - Double(k) * 0.35) / 0.5) * min(1, left / 0.4)
                guard a > 0 else { continue }
                let y = H * 0.6 - CGFloat(k) * (b.lines[0].size.height * 0.75) - CGFloat(1 - a) * 14
                o = alpha(place(l, center: CGPoint(x: W / 2, y: y)), a).composited(over: o)
            }
            return o.cropped(to: frame)

        case "st_fim":
            var o = img
            let a = Self.ease(u / 0.6)
            let lh = (b.lines.first?.size.height ?? 0) * 0.78
            let top = H * 0.48 + CGFloat(b.lines.count - 1) * lh / 2
            for (k, l) in b.lines.enumerated() {
                o = alpha(place(l, center: CGPoint(x: W / 2, y: top - CGFloat(k) * lh - CGFloat(1 - a) * 12)), a).composited(over: o)
            }
            return o.cropped(to: frame)

        case "st_painel":
            // painel de editor falso: propriedades, caixa de seleção com alças e o cursor clicando
            let target = CGRect(x: W * 0.52, y: H * 0.56, width: W * 0.32, height: W * 0.32)
            let k = Self.ease((u - 0.6) / 0.7)
            let lay = canvas { g in
                let mono = Self.font(["Menlo-Bold", "Courier-Bold"], W * 0.024)
                // painel
                let pr = CGRect(x: W * 0.6, y: H * 0.12, width: W * 0.36, height: W * 0.62)
                UIColor(white: 0.07, alpha: 0.88).setFill(); UIBezierPath(roundedRect: pr, cornerRadius: W * 0.02).fill()
                var y = pr.minY + W * 0.025
                for (i, row) in ["PROPRIEDADES", "Tipo: Vídeo", "Camadas  \(min(41, 30 + Int(u * 4)))", "Texto", "Forma", "Ícone", "Foto", "Objeto 3D", "Interface", "Vídeo", "Áudio"].enumerated() {
                    let sel = row == "Vídeo"
                    if sel { col.setFill(); UIBezierPath(roundedRect: CGRect(x: pr.minX + W * 0.015, y: y - W * 0.005, width: pr.width - W * 0.03, height: W * 0.042), cornerRadius: W * 0.008).fill() }
                    if i >= 3 { (sel ? UIColor.white : col).setFill(); UIBezierPath(ovalIn: CGRect(x: pr.minX + W * 0.03, y: y + W * 0.01, width: W * 0.014, height: W * 0.014)).fill() }
                    NSAttributedString(string: row, attributes: [.font: mono, .foregroundColor: i == 0 ? UIColor.white.withAlphaComponent(0.6) : .white]).draw(at: CGPoint(x: pr.minX + (i >= 3 ? W * 0.055 : W * 0.03), y: y))
                    y += W * 0.05
                }
                // caixa de seleção
                if k > 0 {
                    col.setStroke()
                    let box = UIBezierPath(rect: target); box.lineWidth = 2; box.stroke()
                    UIColor.white.setFill()
                    for (x, yy) in [(target.minX, target.minY), (target.maxX, target.minY), (target.minX, target.maxY), (target.maxX, target.maxY), (target.midX, target.minY), (target.midX, target.maxY), (target.minX, target.midY), (target.maxX, target.midY)] {
                        let h = W * 0.016
                        let hr = UIBezierPath(rect: CGRect(x: x - h / 2, y: yy - h / 2, width: h, height: h)); hr.fill(); col.setStroke(); hr.lineWidth = 2; hr.stroke()
                    }
                    let chip = NSAttributedString(string: " Elemento 07 ", attributes: [.font: mono, .foregroundColor: UIColor.white])
                    col.setFill(); UIBezierPath(roundedRect: CGRect(x: target.minX, y: target.minY - W * 0.05, width: chip.size().width, height: chip.size().height + 4), cornerRadius: 4).fill()
                    chip.draw(at: CGPoint(x: target.minX, y: target.minY - W * 0.048))
                    let xy = NSAttributedString(string: " X \(Int(target.midX + CGFloat(sin(u * 3)) * 8)) Y \(Int(target.midY * 2)) ", attributes: [.font: mono, .foregroundColor: UIColor.white])
                    UIColor(white: 0.1, alpha: 0.85).setFill(); UIBezierPath(roundedRect: CGRect(x: target.midX - xy.size().width / 2, y: target.maxY + W * 0.02, width: xy.size().width, height: xy.size().height + 4), cornerRadius: 4).fill()
                    xy.draw(at: CGPoint(x: target.midX - xy.size().width / 2, y: target.maxY + W * 0.022))
                }
                // cursor indo até a caixa e clicando
                let c0 = CGPoint(x: W * 0.2, y: H * 0.85), c1 = CGPoint(x: target.maxX - W * 0.05, y: target.maxY - W * 0.05)
                let cp = CGPoint(x: c0.x + (c1.x - c0.x) * CGFloat(k), y: c0.y + (c1.y - c0.y) * CGFloat(k))
                let click = u > 1.4 && u < 1.6
                if let cur = UIImage(systemName: "cursorarrow", withConfiguration: UIImage.SymbolConfiguration(pointSize: W * (click ? 0.05 : 0.06), weight: .bold))?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                    g.setShadow(offset: CGSize(width: 1, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.6).cgColor)
                    cur.draw(at: cp)
                }
            }
            return alpha(lay, e).composited(over: img).cropped(to: frame)

        default:
            _ = col
            return img
        }
    }

    /// letras recortadas entrando uma a uma, centralizadas em linhas
    private func letters(_ b: Built, over base: CIImage, u: Double, out: Double, y: CGFloat) -> CIImage {
        guard !b.letters.isEmpty else { return base }
        var rows: [[Int]] = [[]]
        var wcur: CGFloat = 0
        for (i, l) in b.letters.enumerated() {
            let w = l.size.width * 0.82
            if wcur + w > W * 0.92, !rows[rows.count - 1].isEmpty { rows.append([]); wcur = 0 }
            rows[rows.count - 1].append(i); wcur += w
        }
        var o = base
        for (ri, row) in rows.enumerated() {
            let rowW = row.reduce(CGFloat(0)) { $0 + b.letters[$1].size.width * 0.82 }
            var x = W / 2 - rowW / 2
            let yy = y - CGFloat(ri) * (b.letters[row.first ?? 0].size.height * 0.85)
            for i in row {
                let l = b.letters[i]
                let a = Self.spring((u - Double(i) * 0.06) / 0.35)
                if u - Double(i) * 0.06 > 0 { o = alpha(place(l, center: CGPoint(x: x + l.size.width * 0.41, y: yy), scale: CGFloat(max(0.05, a))), out).composited(over: o) }
                x += l.size.width * 0.82
            }
        }
        return o
    }
}

private extension UIFont {
    func withTraits(_ t: UIFontDescriptor.SymbolicTraits) -> UIFont {
        guard let d = fontDescriptor.withSymbolicTraits(t) else { return self }
        return UIFont(descriptor: d, size: pointSize)
    }
}
