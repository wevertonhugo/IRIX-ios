import UIKit
import CoreImage

/// Os 12 modelos do banco de legendas (Viral Hormozi, Cinema, Vidro, Neon, Jornal, Pill, Marca-texto, VHS,
/// Documentário, HQ, Fita preta e Gradiente). As bases são desenhadas no tamanho de cada frase, então a caixa
/// sempre acompanha o texto (as PNGs do pacote têm largura fixa e cortariam ou sobrariam).
extension CaptionRenderer {
    struct Template {
        let name: String, font: String, rel: Double, upper: Bool, wordHi: Bool
        let text: UIColor, accent: UIColor, key: UIColor, limits: (Int, Int), vpos: Double
    }

    static func hx(_ s: String) -> UIColor { color(hex: s) ?? .white }

    static let templates: [String: Template] = [
        "hormozi": Template(name: "Viral Hormozi", font: "Inter Black", rel: 0.058, upper: true, wordHi: true, text: .white, accent: hx("ADFF2F"), key: hx("FFE01B"), limits: (3, 18), vpos: 0.30),
        "cinema": Template(name: "Cinema", font: "Inter SemiBold", rel: 0.034, upper: false, wordHi: false, text: hx("FFFCF0"), accent: hx("FFE08A"), key: hx("FFE08A"), limits: (8, 40), vpos: 0.14),
        "vidro": Template(name: "Vidro", font: "Inter SemiBold", rel: 0.036, upper: false, wordHi: false, text: .white, accent: hx("8BD3FF"), key: hx("8BD3FF"), limits: (7, 34), vpos: 0.18),
        "neon": Template(name: "Neon Podcast", font: "Inter Black", rel: 0.040, upper: true, wordHi: true, text: .white, accent: hx("00F0FF"), key: hx("FF2AB4"), limits: (4, 22), vpos: 0.26),
        "jornal": Template(name: "Jornal", font: "Inter SemiBold", rel: 0.034, upper: false, wordHi: false, text: .white, accent: hx("FF5A66"), key: hx("FF5A66"), limits: (7, 38), vpos: 0.14),
        "pill": Template(name: "Pill branca", font: "Inter Black", rel: 0.040, upper: false, wordHi: true, text: hx("18181C"), accent: hx("FE2C55"), key: hx("FE2C55"), limits: (4, 24), vpos: 0.26),
        "marcatexto": Template(name: "Marca-texto", font: "Inter Black", rel: 0.042, upper: false, wordHi: false, text: hx("121216"), accent: hx("B4123C"), key: hx("B4123C"), limits: (5, 26), vpos: 0.24),
        "vhs": Template(name: "Retrô VHS", font: "Courier Bold", rel: 0.040, upper: true, wordHi: false, text: hx("FFEA73"), accent: .white, key: .white, limits: (4, 24), vpos: 0.24),
        "documentario": Template(name: "Documentário", font: "Georgia Bold Italic", rel: 0.036, upper: false, wordHi: false, text: hx("F3EEE2"), accent: hx("DAB260"), key: hx("DAB260"), limits: (7, 36), vpos: 0.16),
        "hq": Template(name: "HQ Pop", font: "Inter Black", rel: 0.044, upper: true, wordHi: true, text: hx("111111"), accent: hx("FF3B5C"), key: hx("FF3B5C"), limits: (3, 18), vpos: 0.28),
        "fita": Template(name: "Fita preta", font: "Inter SemiBold", rel: 0.034, upper: false, wordHi: false, text: .white, accent: hx("FFE01B"), key: hx("FFE01B"), limits: (8, 40), vpos: 0.12),
        "bilhete": Template(name: "Bilhete recortado", font: "Inter Black", rel: 0.05, upper: true, wordHi: false, text: .black, accent: hx("E63946"), key: hx("E63946"), limits: (2, 14), vpos: 0.28),
        "gradiente": Template(name: "Gradiente CTA", font: "Inter Black", rel: 0.042, upper: true, wordHi: false, text: .white, accent: hx("FFF3B0"), key: hx("FFF3B0"), limits: (4, 24), vpos: 0.30),
    ]
    static let templateOrder = ["bilhete", "hormozi", "neon", "pill", "hq", "gradiente", "marcatexto", "vidro", "cinema", "jornal", "documentario", "fita", "vhs"]

    static func tplCase(_ text: String, _ tp: Template, _ c: String) -> String {
        var t = text.trimmingCharacters(in: .whitespaces)
        if c.isEmpty || c == "auto" {
            if tp.upper { t = t.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:…")).uppercased() }
            return t
        }
        return applyCase(t, c)
    }

    /// desenha a legenda no modelo: cada parte é (palavra, cor); `hi` é a palavra falada agora
    static func templateImage(_ style: String, parts: [(String, UIColor)], hi: Int?, font: UIFont, maxWidth: CGFloat, box: UIColor? = nil) -> UIImage? {
        /// a cor de fundo escolhida entra no lugar da cor do modelo, mantendo a transparência dele
        func fillc(_ def: UIColor) -> UIColor { box.map { $0.withAlphaComponent(def.cgColor.alpha) } ?? def }
        guard let tp = templates[style], !parts.isEmpty else { return nil }
        if style == "bilhete" {
            // cada letra num pedaço de papel; a cor do destaque entra na paleta dos papéis
            let accent = parts.first { $0.1 != tp.text }?.1 ?? tp.accent
            let letters = StyleFxRenderer.ransomLetters(parts.map(\.0).joined(separator: " "), height: font.pointSize * 1.3, accent: accent, seed: parts.count * 13 + 7)
            var rows: [[UIImage]] = [[]]
            var wcur: CGFloat = 0
            for l in letters {
                let w = max(l.size.width * 0.82, font.pointSize * 0.4)
                if wcur + w > maxWidth, !rows[rows.count - 1].isEmpty { rows.append([]); wcur = 0 }
                rows[rows.count - 1].append(l); wcur += w
            }
            let rowH = font.pointSize * 1.3 * 1.15
            let width = rows.map { $0.reduce(CGFloat(0)) { $0 + max($1.size.width * 0.82, font.pointSize * 0.4) } }.max() ?? 1
            let size = CGSize(width: ceil(width + font.pointSize), height: ceil(rowH * CGFloat(rows.count) + font.pointSize * 0.6))
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            return UIGraphicsImageRenderer(size: size, format: fmt).image { _ in
                for (ri, row) in rows.enumerated() {
                    let rw = row.reduce(CGFloat(0)) { $0 + max($1.size.width * 0.82, font.pointSize * 0.4) }
                    var x = (size.width - rw) / 2
                    let cy = font.pointSize * 0.3 + rowH * (CGFloat(ri) + 0.5)
                    for l in row {
                        let w = max(l.size.width * 0.82, font.pointSize * 0.4)
                        if l.size.width > 0 { l.draw(at: CGPoint(x: x + w / 2 - l.size.width / 2, y: cy - l.size.height / 2)) }
                        x += w
                    }
                }
            }
        }
        let s = font.pointSize
        let attrs: [NSAttributedString.Key: Any] = [.font: font]
        let space = (" " as NSString).size(withAttributes: attrs).width
        let lineH = font.lineHeight
        // margens internas de cada modelo
        var padX = 0.6 * s, padY = 0.32 * s, leftExtra: CGFloat = 0, topExtra: CGFloat = 0
        switch style {
        case "hormozi": padX = 0.3 * s; padY = 0.2 * s
        case "cinema": padX = 1.0 * s; padY = 0.5 * s
        case "vidro": padX = 0.75 * s; padY = 0.42 * s
        case "neon": padX = 0.9 * s; padY = 0.48 * s; leftExtra = 0.8 * s
        case "jornal": padX = 0.55 * s; padY = 0.36 * s; leftExtra = 0.14 * s; topExtra = 0.62 * s
        case "pill": padX = 0.7 * s; padY = 0.34 * s
        case "marcatexto": padX = 0.85 * s; padY = 0.3 * s
        case "vhs": padX = 1.0 * s; padY = 0.55 * s
        case "documentario": padX = 0.65 * s; padY = 0.42 * s; leftExtra = 0.12 * s
        case "hq": padX = 0.75 * s; padY = 0.36 * s
        case "fita": padX = 0.42 * s; padY = 0.18 * s
        case "gradiente": padX = 0.85 * s; padY = 0.42 * s
        default: break
        }
        // quebra em linhas pela largura disponível
        let widths = parts.map { ($0.0 as NSString).size(withAttributes: attrs).width }
        let avail = max(s * 3, maxWidth - 2 * padX - leftExtra)
        var lines: [[Int]] = [[]]
        var cur: CGFloat = 0
        for i in parts.indices {
            let add = (lines[lines.count - 1].isEmpty ? 0 : space) + widths[i]
            if !lines[lines.count - 1].isEmpty && cur + add > avail { lines.append([i]); cur = widths[i] } else { lines[lines.count - 1].append(i); cur += add }
        }
        let lineW = lines.map { l in l.reduce(CGFloat(0)) { $0 + widths[$1] } + space * CGFloat(max(0, l.count - 1)) }
        let textW = ceil(lineW.max() ?? 0), textH = ceil(lineH * CGFloat(lines.count))
        let outer = (style == "cinema" || style == "gradiente" ? 0.9 : style == "hq" || style == "marcatexto" ? 0.6 : 0.3) * s
        let bgW = textW + 2 * padX + leftExtra, bgH = textH + 2 * padY
        let size = CGSize(width: ceil(bgW + 2 * outer), height: ceil(bgH + topExtra + 2 * outer))
        let bg = CGRect(x: outer, y: outer + topExtra, width: bgW, height: bgH)
        let textOrigin = CGPoint(x: bg.minX + padX + leftExtra, y: bg.minY + padY)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let g = ctx.cgContext
            let space3 = CGColorSpaceCreateDeviceRGB()
            func grad(_ cols: [UIColor], _ a: CGPoint, _ b: CGPoint) {
                if let gr = CGGradient(colorsSpace: space3, colors: cols.map(\.cgColor) as CFArray, locations: nil) { g.drawLinearGradient(gr, start: a, end: b, options: []) }
            }
            if style == "hq" || style == "marcatexto" {
                g.translateBy(x: size.width / 2, y: size.height / 2); g.rotate(by: (style == "hq" ? -2.0 : -1.2) * .pi / 180); g.translateBy(x: -size.width / 2, y: -size.height / 2)
            }
            // fundo
            switch style {
            case "cinema":
                g.saveGState()
                g.setShadow(offset: .zero, blur: s * 1.1, color: UIColor.black.withAlphaComponent(0.75).cgColor)
                fillc(UIColor.black.withAlphaComponent(0.32)).setFill()
                UIBezierPath(roundedRect: bg.insetBy(dx: s * 0.2, dy: s * 0.15), cornerRadius: bg.height / 2).fill()
                g.restoreGState()
            case "vidro":
                let p = UIBezierPath(roundedRect: bg, cornerRadius: s * 0.45)
                fillc(hx("1C2230").withAlphaComponent(0.76)).setFill(); p.fill()
                g.saveGState(); p.addClip()
                grad([UIColor.white.withAlphaComponent(0.16), UIColor.white.withAlphaComponent(0)], CGPoint(x: 0, y: bg.minY), CGPoint(x: 0, y: bg.midY))
                g.restoreGState()
                UIColor.white.withAlphaComponent(0.55).setStroke(); p.lineWidth = max(1.5, s * 0.04); p.stroke()
            case "neon":
                let p = UIBezierPath(roundedRect: bg, cornerRadius: bg.height / 2)
                fillc(hx("0C0E18").withAlphaComponent(0.92)).setFill(); p.fill()
                g.saveGState()
                g.setShadow(offset: .zero, blur: s * 0.5, color: hx("FF2AB4").withAlphaComponent(0.7).cgColor)
                g.addPath(p.cgPath); g.setLineWidth(s * 0.12); g.replacePathWithStrokedPath(); g.clip()
                grad([hx("00F0FF"), hx("FF2AB4")], CGPoint(x: bg.minX, y: 0), CGPoint(x: bg.maxX, y: 0))
                g.restoreGState()
                hx("00F0FF").setFill()
                let d = s * 0.32
                UIBezierPath(ovalIn: CGRect(x: bg.minX + padX * 0.75, y: bg.midY - d / 2, width: d, height: d)).fill()
            case "jornal":
                fillc(hx("0E1626").withAlphaComponent(0.94)).setFill(); UIBezierPath(rect: bg).fill()
                hx("D61826").setFill(); UIBezierPath(rect: CGRect(x: bg.minX, y: bg.minY, width: leftExtra, height: bg.height)).fill()
                UIColor.white.withAlphaComponent(0.85).setFill(); UIBezierPath(rect: CGRect(x: bg.minX + leftExtra, y: bg.maxY - s * 0.06, width: bg.width - leftExtra, height: s * 0.06)).fill()
                let tf = UIFont.systemFont(ofSize: s * 0.36, weight: .black)
                let tag = NSAttributedString(string: "DESTAQUE", attributes: [.font: tf, .foregroundColor: UIColor.white, .kern: s * 0.02])
                let tw = tag.size().width + s * 0.6
                let tr = UIBezierPath()
                tr.move(to: CGPoint(x: bg.minX, y: bg.minY)); tr.addLine(to: CGPoint(x: bg.minX, y: bg.minY - topExtra))
                tr.addLine(to: CGPoint(x: bg.minX + tw + s * 0.25, y: bg.minY - topExtra)); tr.addLine(to: CGPoint(x: bg.minX + tw, y: bg.minY)); tr.close()
                hx("D61826").setFill(); tr.fill()
                tag.draw(at: CGPoint(x: bg.minX + s * 0.3, y: bg.minY - topExtra + (topExtra - tf.lineHeight) / 2))
            case "pill":
                g.saveGState(); g.setShadow(offset: CGSize(width: 0, height: s * 0.08), blur: s * 0.3, color: UIColor.black.withAlphaComponent(0.35).cgColor)
                fillc(UIColor.white).setFill(); UIBezierPath(roundedRect: bg, cornerRadius: s * 0.32).fill(); g.restoreGState()
            case "marcatexto":
                let k = s * 0.35
                let p = UIBezierPath()
                p.move(to: CGPoint(x: bg.minX + k, y: bg.minY)); p.addLine(to: CGPoint(x: bg.maxX, y: bg.minY + s * 0.05))
                p.addLine(to: CGPoint(x: bg.maxX - k, y: bg.maxY)); p.addLine(to: CGPoint(x: bg.minX, y: bg.maxY - s * 0.05)); p.close()
                fillc(hx("FFE824").withAlphaComponent(0.95)).setFill(); p.fill()
            case "vhs":
                fillc(UIColor.black.withAlphaComponent(0.72)).setFill(); UIBezierPath(rect: bg).fill()
                UIColor.white.withAlphaComponent(0.06).setFill()
                var y = bg.minY; while y < bg.maxY { UIBezierPath(rect: CGRect(x: bg.minX, y: y, width: bg.width, height: max(1, s * 0.04))).fill(); y += s * 0.12 }
                let c = s * 0.4, lw = max(2, s * 0.07)
                hx("FFEA73").setStroke()
                for (cx, cy, dx, dy) in [(bg.minX, bg.minY, 1.0, 1.0), (bg.maxX, bg.minY, -1.0, 1.0), (bg.minX, bg.maxY, 1.0, -1.0), (bg.maxX, bg.maxY, -1.0, -1.0)] {
                    let p = UIBezierPath(); p.lineWidth = lw
                    p.move(to: CGPoint(x: cx + c * dx, y: cy)); p.addLine(to: CGPoint(x: cx, y: cy)); p.addLine(to: CGPoint(x: cx, y: cy + c * dy)); p.stroke()
                }
            case "documentario":
                fillc(hx("121316").withAlphaComponent(0.9)).setFill(); UIBezierPath(rect: bg).fill()
                hx("DAB260").setFill(); UIBezierPath(rect: CGRect(x: bg.minX, y: bg.minY, width: leftExtra, height: bg.height)).fill()
            case "hq":
                let off = s * 0.18
                hx("FFD600").setFill(); UIBezierPath(roundedRect: bg.offsetBy(dx: off, dy: off), cornerRadius: s * 0.12).fill()
                let p = UIBezierPath(roundedRect: bg, cornerRadius: s * 0.12)
                fillc(UIColor.white).setFill(); p.fill()
                UIColor.black.setStroke(); p.lineWidth = max(2, s * 0.09); p.stroke()
                hx("FF3B5C").setFill(); let d = s * 0.22
                UIBezierPath(ovalIn: CGRect(x: bg.minX + s * 0.15, y: bg.minY + s * 0.15, width: d, height: d)).fill()
            case "fita":
                fillc(hx("0A0A0C").withAlphaComponent(0.84)).setFill(); UIBezierPath(roundedRect: bg, cornerRadius: s * 0.12).fill()
            case "gradiente":
                let p = UIBezierPath(roundedRect: bg, cornerRadius: bg.height / 2)
                g.saveGState(); g.setShadow(offset: .zero, blur: s * 0.9, color: hx("EC4899").withAlphaComponent(0.7).cgColor)
                hx("EC4899").setFill(); p.fill(); g.restoreGState()
                g.saveGState(); p.addClip()
                grad(box.map { [$0, $0.withAlphaComponent(0.8)] } ?? [hx("6D28D9"), hx("EC4899"), hx("F97316")], CGPoint(x: bg.minX, y: 0), CGPoint(x: bg.maxX, y: 0))
                g.restoreGState()
            default: break
            }
            // texto, palavra por palavra (permite caixa na palavra falada)
            for (li, l) in lines.enumerated() {
                var x = textOrigin.x + (textW - lineW[li]) / 2
                let y = textOrigin.y + CGFloat(li) * lineH
                for i in l {
                    var col = parts[i].1
                    let wr = CGRect(x: x, y: y, width: widths[i], height: lineH)
                    if style == "hormozi" && i == hi {
                        col = hx("0B0B0B")
                        let p = UIBezierPath(roundedRect: wr.insetBy(dx: -s * 0.14, dy: s * 0.02), cornerRadius: s * 0.14)
                        tp.accent.setFill(); p.fill()
                        UIColor.black.setStroke(); p.lineWidth = s * 0.06; p.stroke()
                    }
                    if style == "hormozi" && i != hi {
                        NSAttributedString(string: parts[i].0, attributes: [.font: font, .strokeColor: UIColor.black, .strokeWidth: 26, .foregroundColor: UIColor.clear]).draw(at: wr.origin)
                    }
                    if style == "vhs" {
                        NSAttributedString(string: parts[i].0, attributes: [.font: font, .foregroundColor: UIColor.red.withAlphaComponent(0.65)]).draw(at: CGPoint(x: wr.minX - s * 0.05, y: wr.minY))
                        NSAttributedString(string: parts[i].0, attributes: [.font: font, .foregroundColor: UIColor.cyan.withAlphaComponent(0.65)]).draw(at: CGPoint(x: wr.minX + s * 0.05, y: wr.minY))
                    }
                    g.saveGState()
                    if style == "cinema" || style == "gradiente" || style == "hormozi" && i != hi {
                        g.setShadow(offset: CGSize(width: 0, height: s * 0.05), blur: s * 0.18, color: UIColor.black.withAlphaComponent(0.6).cgColor)
                    }
                    if style == "neon" && i == hi { g.setShadow(offset: .zero, blur: s * 0.35, color: col.cgColor) }
                    NSAttributedString(string: parts[i].0, attributes: [.font: font, .foregroundColor: col]).draw(at: wr.origin)
                    g.restoreGState()
                    x += widths[i] + space
                }
            }
        }
    }

    /// legenda de um evento no modelo escolhido, com entrada suave
    func templateCaption(_ ev: CaptionEvent, _ t: Double, _ tp: Template) -> CIImage? {
        let fsize = ev.emphasis ? size * 1.12 : size
        let font = Self.uiFont(fontName, size: fsize)
        let words: [String] = ev.words.isEmpty ? Self.tplCase(ev.text, tp, caseMode).split(separator: " ").map(String.init) : ev.words.map { Self.tplCase($0.text, tp, caseMode) }
        var k = -1
        if tp.wordHi && !ev.words.isEmpty { for (j, w) in ev.words.enumerated() where w.outStart <= t || j == 0 { k = j } }
        let key = "tpl-\(style)-\(ev.wi)-\(k)-\(ev.emphasis)"
        guard let img = cachedImage(key, {
            if style == "bilhete" {
                let col = accent
                return Self.templateImage(style, parts: words.map { ($0, $0 == words.first ? col : tp.text) }, hi: nil, font: font, maxWidth: maxWidth, box: boxColor).flatMap { $0.cgImage }.map { CIImage(cgImage: $0) }
            }
            let parts: [(String, UIColor)] = words.enumerated().map { j, w in
                if j == k && style != "hormozi" { return (w, accent) }
                if j < ev.words.count && ev.words[j].key { return (w, keyCol) }
                return (w, prim)
            }
            return Self.templateImage(style, parts: parts, hi: k >= 0 ? k : nil, font: font, maxWidth: maxWidth, box: boxColor).flatMap { $0.cgImage }.map { CIImage(cgImage: $0) }
        }) else { return nil }
        let since = t - ev.outStart
        let pop: CGFloat = since < 0.1 ? CGFloat(0.9 + 0.1 * since / 0.1) : 1
        let a = min(1, min(since / 0.08, (ev.outEnd - t) / 0.08))
        let top = t < hookTopUntil ? true : alignTop
        return placed(img, top: top, margin: t < hookTopUntil ? H * 0.09 : marginV, scale: pop, alpha: CGFloat(max(0, a)))
    }
}
