import UIKit
import CoreImage

/// Desenha legendas e o texto do gancho como no Editto do Windows (porte de captions.py: estilos moderna, karaokê,
/// clássica e elegante; destaque, fonte, cor, formato das letras, posição fora do rosto, tamanho e deslocamento).
final class CaptionRenderer {
    struct StyleDef { var font: String; var rel: Double; var prim: UIColor; var outline: UIColor; var shadow: Double; var border: Double; var box: Bool; var accent: UIColor; var vpos: Double }

    static let highlights: [String: UIColor] = [
        "amarelo": UIColor(red: 1, green: 225 / 255, blue: 0, alpha: 1), "verde": UIColor(red: 0x32 / 255.0, green: 0xE6 / 255.0, blue: 0x57 / 255.0, alpha: 1),
        "rosa": UIColor(red: 1, green: 0x5C / 255.0, blue: 0xB4 / 255.0, alpha: 1), "roxo": UIColor(red: 0x8B / 255.0, green: 0x5C / 255.0, blue: 1, alpha: 1),
        "ciano": UIColor(red: 0x22 / 255.0, green: 0xD3 / 255.0, blue: 0xEE / 255.0, alpha: 1), "laranja": UIColor(red: 1, green: 0x8C / 255.0, blue: 0x24 / 255.0, alpha: 1),
        "branco": .white]

    static let defs: [String: StyleDef] = baseDefs.merging(templates.mapValues { StyleDef(font: $0.font, rel: $0.rel, prim: $0.text, outline: .clear, shadow: 0, border: 0, box: true, accent: $0.accent, vpos: $0.vpos) }) { a, _ in a }
    static let baseDefs: [String: StyleDef] = [
        "moderna": StyleDef(font: "Anton", rel: 0.074, prim: .white, outline: .black, shadow: 1.5, border: 7, box: false, accent: highlights["amarelo"]!, vpos: 0.30),
        "karaoke": StyleDef(font: "Inter Black", rel: 0.062, prim: .white, outline: .black, shadow: 1.2, border: 7, box: false, accent: highlights["amarelo"]!, vpos: 0.30),
        "diario": StyleDef(font: "Inter SemiBold", rel: 0.029, prim: .white, outline: UIColor.black.withAlphaComponent(0.35), shadow: 2.6, border: 2, box: false, accent: .white, vpos: 0.22),
        "minima": StyleDef(font: "Inter SemiBold", rel: 0.034, prim: .white, outline: UIColor.black.withAlphaComponent(0.55), shadow: 2.2, border: 3, box: false, accent: .white, vpos: 0.30),
        "classica": StyleDef(font: "Inter SemiBold", rel: 0.036, prim: .white, outline: UIColor.black.withAlphaComponent(0.5), shadow: 0, border: 10, box: true, accent: highlights["amarelo"]!, vpos: 0.12),
        "impacto": StyleDef(font: "Anton", rel: 0.092, prim: .white, outline: .black, shadow: 2.0, border: 9, box: false, accent: highlights["amarelo"]!, vpos: 0.32),
        "caixa": StyleDef(font: "Inter Black", rel: 0.046, prim: .white, outline: .clear, shadow: 0, border: 14, box: true, accent: highlights["amarelo"]!, vpos: 0.24),
        "elegante": StyleDef(font: "Inter Display Light", rel: 0.040, prim: UIColor(white: 0.96, alpha: 1), outline: UIColor.black.withAlphaComponent(0.6), shadow: 1.2, border: 0, box: false, accent: UIColor(red: 1, green: 0xD7 / 255.0, blue: 0x91 / 255.0, alpha: 1), vpos: 0.16),
    ]

    /// fontes do Editto (incluídas no app) e equivalentes no iPhone para as fontes do Windows
    static let fontNames: [String] = ["Anton", "Inter Black", "Inter", "Inter SemiBold", "Inter Display Light", "Arial Black", "Impact", "Georgia", "Segoe UI Black", "Verdana"]
    static func uiFont(_ name: String, size: CGFloat) -> UIFont {
        let map: [String: [String]] = [
            "Anton": ["Anton-Regular", "Anton"], "Inter Black": ["Inter-Black", "Inter Black"], "Inter": ["Inter-Regular", "Inter"],
            "Inter SemiBold": ["Inter-SemiBold"], "Inter Display Light": ["InterDisplay-Light", "Inter-Light"], "Inter Display Medium": ["InterDisplay-Medium", "Inter-Medium"],
            "Arial Black": ["Arial-BoldMT"], "Georgia Bold Italic": ["Georgia-BoldItalic"], "Courier Bold": ["Courier-Bold"], "Impact": ["Anton-Regular"], "Georgia": ["Georgia"], "Verdana": ["Verdana"], "Segoe UI Black": [],
        ]
        for n in map[name] ?? [name] { if let f = UIFont(name: n, size: size) { return f } }
        let weight: UIFont.Weight = name.contains("Black") || name == "Anton" || name == "Impact" ? .black : name.contains("Light") ? .light : name.contains("SemiBold") ? .semibold : .regular
        return UIFont.systemFont(ofSize: size, weight: weight)
    }

    static func color(hex: String) -> UIColor? {
        let c = hex.trimmingCharacters(in: CharacterSet(charactersIn: "# "))
        guard c.count == 6, let v = Int(c, radix: 16) else { return nil }
        return UIColor(red: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255, alpha: 1)
    }

    static func applyCase(_ t: String, _ c: String) -> String { c == "upper" ? t.uppercased() : c == "lower" ? t.lowercased() : t }
    static func clean(_ text: String, _ style: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        if ["moderna", "impacto", "karaoke", "elegante", "minima"].contains(style) { t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:…!?")) }
        if style == "moderna" || style == "karaoke" || style == "impacto" { t = t.uppercased() }
        if style == "minima" { t = t.lowercased() }
        return t
    }
    static func cased(_ text: String, _ style: String, _ c: String) -> String {
        if c.isEmpty || c == "auto" { return clean(text, style) }
        var t = text.trimmingCharacters(in: .whitespaces)
        if ["moderna", "karaoke", "elegante", "minima"].contains(style) { t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:…")) }
        return applyCase(t, c)
    }

    let W: CGFloat, H: CGFloat
    let style: String
    let def: StyleDef
    let prim: UIColor, accent: UIColor
    let fontName: String
    let caseMode: String
    let size: CGFloat
    let marginV: CGFloat
    let keyCol: UIColor
    let boxColor: UIColor?
    let alignTop: Bool
    let hookTopUntil: Double
    let maxWidth: CGFloat
    let events: [CaptionEvent]
    let title: TitleOverlay?
    let cta: TitleOverlay?
    let stickers: [StickerEvent]
    private var cache: [String: CIImage] = [:]
    private var cacheOrder: [String] = []
    private let lock = NSLock()

    init(_ tl: Timeline) {
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        style = Self.defs[tl.captionStyle] != nil ? tl.captionStyle : "moderna"
        def = Self.defs[style]!
        let cp = tl.captionPos
        var acc = def.accent
        if let h = Self.highlights[cp.highlight], ["moderna", "impacto", "karaoke", "classica", "caixa"].contains(style) { acc = h } else if let h = Self.color(hex: cp.highlight) { acc = h }
        accent = acc
        boxColor = Self.color(hex: cp.boxColor)
        keyCol = Self.color(hex: cp.keyColor) ?? Self.templates[style]?.key ?? (style == "karaoke" ? Self.highlights["verde"]! : style == "minima" || style == "diario" ? Self.highlights["amarelo"]! : (style == "moderna" ? Self.highlights["ciano"]! : acc))
        prim = Self.color(hex: cp.color) ?? def.prim
        fontName = cp.font.isEmpty ? def.font : cp.font
        caseMode = cp.textCase
        let base = W > H ? min(W, H) : H
        var sz = base * CGFloat(def.rel) * (H >= W ? 1.0 : 1.55)
        var mv = H * CGFloat(def.vpos)
        var top = false
        if let y = cp.y {
            if cp.align == "top" { top = true; mv = max(10, H * CGFloat(y) - sz * 0.6) } else { mv = max(10, H * (1 - CGFloat(y)) - sz * 0.6) }
        }
        if abs(cp.scale - 1) > 1e-3 { sz *= CGFloat(cp.scale) }
        if abs(cp.offset) > 1e-4 { mv = max(10, min(H * 0.9, mv + (top ? CGFloat(cp.offset) * H : -CGFloat(cp.offset) * H))) }
        size = sz; marginV = mv; alignTop = top
        hookTopUntil = tl.hookTopUntil ?? -1
        maxWidth = W * 0.84
        events = tl.captions
        title = tl.title
        cta = tl.cta
        stickers = tl.stickers ?? []
    }

    // MARK: desenho
    private func attributed(_ parts: [(String, UIColor)], font: UIFont, spacing: CGFloat) -> NSAttributedString {
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        let s = NSMutableAttributedString()
        for (i, p) in parts.enumerated() {
            s.append(NSAttributedString(string: (i == 0 ? "" : " ") + p.0, attributes: [.font: font, .foregroundColor: p.1, .paragraphStyle: para, .kern: spacing]))
        }
        return s
    }

    /// imagem do texto (contorno por baixo, preenchimento por cima, sombra e caixa opaca quando o estilo pede)
    private func image(_ parts: [(String, UIColor)], font: UIFont, outline: UIColor, border: CGFloat, shadow: CGFloat, box: UIColor?, boxPad: CGFloat, spacing: CGFloat = 0) -> CIImage? {
        let text = attributed(parts, font: font, spacing: spacing)
        let bounds = text.boundingRect(with: CGSize(width: maxWidth, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let pad = max(border, boxPad) + shadow + 4
        let size = CGSize(width: ceil(bounds.width) + 2 * pad, height: ceil(bounds.height) + 2 * pad)
        guard size.width > 2, size.height > 2 else { return nil }
        let fmt = UIGraphicsImageRendererFormat()
        fmt.scale = 1; fmt.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let rect = CGRect(x: pad, y: pad, width: ceil(bounds.width), height: ceil(bounds.height))
            if let box {
                box.setFill()
                UIBezierPath(rect: rect.insetBy(dx: -boxPad, dy: -boxPad * 0.6)).fill()
            }
            if shadow > 0 {
                ctx.cgContext.setShadow(offset: CGSize(width: shadow, height: shadow), blur: shadow * 1.5, color: UIColor.black.withAlphaComponent(0.55).cgColor)
            }
            if border > 0 && box == nil {
                let stroke = NSMutableAttributedString(attributedString: text)
                stroke.addAttributes([.strokeColor: outline, .strokeWidth: border * 2 / font.pointSize * 100, .foregroundColor: UIColor.clear], range: NSRange(location: 0, length: stroke.length))
                stroke.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
                ctx.cgContext.setShadow(offset: .zero, blur: 0, color: nil)
            }
            text.draw(with: rect, options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        guard let cg = img.cgImage else { return nil }
        return CIImage(cgImage: cg)
    }

    private func cached(_ key: String, _ make: () -> CIImage?) -> CIImage? {
        lock.lock(); defer { lock.unlock() }
        if let c = cache[key] { return c }
        guard let img = make() else { return nil }
        cache[key] = img
        cacheOrder.append(key)
        if cacheOrder.count > 24 { cache.removeValue(forKey: cacheOrder.removeFirst()) }
        return img
    }

    /// posiciona a imagem (coordenadas do Core Image: origem embaixo) com fade e "pop"
    private func place(_ img: CIImage, top: Bool, margin: CGFloat, scale: CGFloat, alpha: CGFloat) -> CIImage {
        let w = img.extent.width, h = img.extent.height
        let x = (W - w) / 2
        let y = top ? H - margin - h : margin
        var out = img
        if abs(scale - 1) > 0.001 {
            out = out.transformed(by: CGAffineTransform(translationX: -w / 2, y: -h / 2).concatenating(CGAffineTransform(scaleX: scale, y: scale)).concatenating(CGAffineTransform(translationX: w / 2, y: h / 2)))
        }
        out = out.transformed(by: CGAffineTransform(translationX: x, y: y))
        if alpha < 0.999 {
            out = out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: max(0, alpha))])
        }
        return out
    }

    /// camadas de texto para o instante t (vídeo editado)
    /// centro vertical da legenda e tamanho da letra, como frações da altura (para o editor na tela)
    var layoutFractions: (centerY: Double, size: Double) {
        let cy = alignTop ? (marginV + size * 0.6) / H : (H - marginV - size * 0.6) / H
        return (Double(cy), Double(size / H))
    }

    func overlay(at t: Double) -> CIImage? {
        var layers: [CIImage] = []
        if let ev = events.first(where: { $0.outStart <= t && t < $0.outEnd }), let img = captionImage(ev, t) { layers.append(img) }
        if let tt = title, tt.start <= t && t < tt.end, let img = titleImage(tt, t) { layers.append(img) }
        if let cc = cta, cc.start <= t && t < cc.end + 0.05, let img = titleImage(cc, min(t, cc.end - 0.23)) { layers.append(img) }
        for st in stickers where st.start <= t && t < st.end { if let img = stickerImage(st, t) { layers.append(img) } }
        guard var out = layers.first else { return nil }
        for l in layers.dropFirst() { out = l.composited(over: out) }
        return out
    }

    func cachedImage(_ key: String, _ make: () -> CIImage?) -> CIImage? { cached(key, make) }
    func placed(_ img: CIImage, top: Bool, margin: CGFloat, scale: CGFloat, alpha: CGFloat) -> CIImage { place(img, top: top, margin: margin, scale: scale, alpha: alpha) }

    private func captionImage(_ ev: CaptionEvent, _ t: Double) -> CIImage? {
        if let tp = Self.templates[style] {
            guard let c = templateCaption(ev, t, tp) else { return nil }
            return withEmoji(c, capHeight: c.extent.height, ev, t, size)
        }
        let emph = ev.emphasis
        let fsize = emph ? size * 1.18 : size
        let fname = (emph && style == "elegante" && fontName == def.font) ? "Inter Display Medium" : fontName
        let font = Self.uiFont(fname, size: fsize)
        let border = CGFloat(def.box ? 0 : def.border), shadow = CGFloat(def.shadow)
        let basePrim = emph && (style == "classica" || style == "elegante") ? accent : prim
        if (style == "karaoke" || style == "moderna" || style == "impacto") && !ev.words.isEmpty {
            let words = ev.words.map { style == "karaoke" || style == "moderna" || style == "impacto" ? Self.cased($0.text, style, caseMode) : Self.applyCase($0.text, caseMode) }
            var k = 0
            for (j, w) in ev.words.enumerated() where w.outStart <= t || j == 0 { k = j }
            let key = "\(ev.wi)-\(k)-\(emph)"
            guard let img = cached(key, {
                let parts: [(String, UIColor)] = words.enumerated().map { j, w in
                    if ev.words[j].key && !(style == "karaoke" && j == k) { return (w, keyCol) }
                    if style == "karaoke" { return (w, j <= k ? accent : prim) }
                    let hl = emph ? prim : accent
                    return (j == k ? w : w, j == k ? hl : (emph ? accent : prim))
                }
                return image(parts, font: font, outline: def.outline, border: border, shadow: shadow, box: nil, boxPad: 0)
            }) else { return nil }
            let since = t - ev.outStart
            let pop: CGFloat = since < (style == "karaoke" ? 0.08 : 0.09) ? CGFloat((style == "karaoke" ? 1.06 : 1.08) - (style == "karaoke" ? 0.06 : 0.08) * since / (style == "karaoke" ? 0.08 : 0.09)) : 1
            return withEmoji(place(img, top: t < hookTopUntil ? true : alignTop, margin: t < hookTopUntil ? H * 0.09 : marginV, scale: pop, alpha: 1), capHeight: img.extent.height, ev, t, fsize)
        }
        let text = Self.cased(ev.text, style, caseMode)
        let key = "\(ev.wi)-all-\(emph)"
        let hasKey = ev.words.contains { $0.key } && ev.words.map(\.text).joined(separator: " ") == ev.text
        guard let img = cached(key, {
            image(hasKey ? ev.words.map { (Self.cased($0.text, style, caseMode), $0.key ? keyCol : basePrim) } : [(text, basePrim)], font: font, outline: def.outline, border: style == "classica" ? 0 : border, shadow: shadow,
                  box: style == "classica" ? UIColor.black.withAlphaComponent(0.5) : nil, boxPad: style == "classica" ? 14 : 0, spacing: style == "elegante" ? 1 : 0)
        }) else { return nil }
        let fade = style == "elegante" ? 0.18 : 0.06
        let a = min(1, min((t - ev.outStart) / fade, (ev.outEnd - t) / fade))
        return withEmoji(place(img, top: t < hookTopUntil ? true : alignTop, margin: t < hookTopUntil ? H * 0.09 : marginV, scale: 1, alpha: CGFloat(max(0, a))), capHeight: img.extent.height, ev, t, fsize)
    }

    /// emoji em cima da legenda, com um pulinho na entrada
    private func withEmoji(_ cap: CIImage, capHeight: CGFloat, _ ev: CaptionEvent, _ t: Double, _ fsize: CGFloat) -> CIImage {
        guard let e = ev.emoji else { return cap }
        let es = fsize * 1.25
        guard let img = cached("emoji-\(e)-\(Int(es))", {
            let ns = e as NSString
            let f = UIFont.systemFont(ofSize: es)
            let sz = ns.size(withAttributes: [.font: f])
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            let ui = UIGraphicsImageRenderer(size: CGSize(width: ceil(sz.width) + 8, height: ceil(sz.height) + 8), format: fmt).image { _ in ns.draw(at: CGPoint(x: 4, y: 4), withAttributes: [.font: f]) }
            return ui.cgImage.map { CIImage(cgImage: $0) }
        }) else { return cap }
        let since = t - ev.outStart
        let sc: CGFloat = since < 0.12 ? CGFloat(0.4 + 0.75 * since / 0.12) : since < 0.22 ? CGFloat(1.15 - 0.15 * (since - 0.12) / 0.1) : 1
        let gap = fsize * 0.12
        var margin = alignTop ? marginV - img.extent.height - gap : marginV + capHeight + gap
        if alignTop && margin < H * 0.03 { margin = marginV + capHeight + gap }
        return place(img, top: alignTop, margin: margin, scale: sc, alpha: 1).composited(over: cap)
    }

    static func rgb(_ h: Int) -> UIColor { UIColor(red: CGFloat((h >> 16) & 255) / 255, green: CGFloat((h >> 8) & 255) / 255, blue: CGFloat(h & 255) / 255, alpha: 1) }
    /// (letras, caixa ou nil para contorno, tem caixa)
    static let titleLooks: [String: (UIColor, UIColor?, Bool)] = [
        "amarelo": (UIColor(white: 0.063, alpha: 1), rgb(0xFFD500), true),
        "branco": (UIColor(white: 0.063, alpha: 1), .white, true),
        "preto": (.white, UIColor(white: 0.05, alpha: 1), true),
        "vermelho": (.white, rgb(0xE5202E), true),
        "rosa": (.white, rgb(0xFF2D87), true),
        "roxo": (.white, rgb(0x7C56F2), true),
        "azul": (.white, rgb(0x1F6BFF), true),
        "ciano": (UIColor(white: 0.063, alpha: 1), rgb(0x22E1F0), true),
        "verde": (UIColor(white: 0.063, alpha: 1), rgb(0x39FF6A), true),
        "laranja": (UIColor(white: 0.063, alpha: 1), rgb(0xFF8A00), true),
        "contorno": (.white, nil, false),
        "contorno_amarelo": (rgb(0xFFD500), nil, false),
        "contorno_rosa": (rgb(0xFF2D87), nil, false),
        "contorno_verde": (rgb(0x39FF6A), nil, false)]

    /// figurinha: selo branco com emoji e palavra que entra com "pop", balança de leve e some
    private func stickerImage(_ st: StickerEvent, _ t: Double) -> CIImage? {
        let fsize = H * (H >= W ? 0.034 : 0.05)
        let font = Self.uiFont("Inter Black", size: fsize)
        guard let img = cached("sticker-\(st.text)", {
            image([(st.text, UIColor(white: 0.06, alpha: 1))], font: font, outline: .clear, border: 0, shadow: 0, box: .white, boxPad: 16, spacing: 0)
        }) else { return nil }
        let since = t - st.start
        var sc: CGFloat = 1
        if since < 0.14 { sc = CGFloat(0.3 + 0.85 * since / 0.14) } else if since < 0.26 { sc = CGFloat(1.15 - 0.15 * (since - 0.14) / 0.12) }
        let a = CGFloat(max(0, min(1, min(since / 0.08, (st.end - t) / 0.2))))
        let ang = CGFloat(sin(since * 5) * 0.06) - 0.08
        let w = img.extent.width, h = img.extent.height
        var out = img.transformed(by: CGAffineTransform(translationX: -w / 2, y: -h / 2)
            .concatenating(CGAffineTransform(rotationAngle: ang))
            .concatenating(CGAffineTransform(scaleX: sc, y: sc)))
        let cx = W * CGFloat(st.x), cy = H - H * CGFloat(st.y) - h / 2
        out = out.transformed(by: CGAffineTransform(translationX: max(w / 2 + 10, min(W - w / 2 - 10, cx)), y: cy))
        if a < 0.999 { out = out.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: a)]) }
        return out
    }

    private func titleImage(_ tt: TitleOverlay, _ t: Double) -> CIImage? {
        var look = Self.titleLooks[tt.style] ?? Self.titleLooks["amarelo"]!
        if let bg = Self.color(hex: tt.bg) { look.1 = bg; look.2 = true }
        if let fg = Self.color(hex: tt.fg) { look.0 = fg }
        let fsize = H * (H >= W ? 0.058 : 0.085)
        let font = Self.uiFont("Anton", size: fsize)
        guard let img = cached("title-\(tt.text)-\(tt.style)-\(tt.bg)-\(tt.fg)", {
            image([(tt.text, look.0)], font: font, outline: .black, border: look.2 ? 0 : 6, shadow: 0, box: look.1, boxPad: look.2 ? 14 : 0, spacing: 1)
        }) else { return nil }
        let since = t - tt.start
        var sc: CGFloat = 1
        if since < 0.16 { sc = CGFloat(0.70 + (1.06 - 0.70) * since / 0.16) } else if since < 0.26 { sc = CGFloat(1.06 - 0.06 * (since - 0.16) / 0.10) }
        let a = min(1, min(since / 0.12, (tt.end - t) / 0.22))
        return place(img, top: true, margin: H * CGFloat(tt.y), scale: sc, alpha: CGFloat(max(0, a)))
    }
}
