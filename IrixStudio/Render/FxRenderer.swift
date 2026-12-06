import CoreImage
import UIKit
import Vision
import AVFoundation

/// Efeitos especiais de tela cheia com profundidade (a pessoa recortada fica na frente do efeito):
/// holofote (texto neon atrás da cabeça), documentário (P&B com brilho e frases atrás), widgets de vidro e órbita 3D.
final class FxRenderer {
    static let kinds: Set<String> = ["holofote", "documentario", "vidro", "orbita"]

    struct Img { var img: CIImage; var size: CGSize }
    struct Built {
        var card: MotionCard
        var title: Img? = nil
        var lines: [Img] = []
        var sub: Img? = nil
        var follow: (Img, Img)? = nil
        var cursor: Img? = nil
        var widgets: [(content: Img, mask: CIImage, rect: CGRect)] = []
        var phones: [[Img]] = []
    }
    private var built: [Built] = []
    let W: CGFloat, H: CGFloat
    let accent: UIColor
    private let clear: CIImage

    init(_ tl: Timeline) {
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        accent = CaptionRenderer.color(hex: tl.cardColor ?? MotionCards.defaultColor) ?? .orange
        clear = CIImage(color: .clear).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        for c in tl.cards ?? [] where Self.kinds.contains(c.kind) { built.append(build(c)) }
    }

    var isEmpty: Bool { built.isEmpty }

    /// prévia de um efeito num quadro do seu vídeo (galeria de efeitos)
    static func preview(_ kind: String, _ img: CIImage, title: String) -> CIImage {
        let W = Int(img.extent.width), H = Int(img.extent.height)
        let base = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        var tl = Timeline(sourceWidth: W, sourceHeight: H, width: W, height: H, fps: 30, clips: [])
        switch kind {
        case "zoom":
            let s: CGFloat = 1.35
            return base.transformed(by: CGAffineTransform(translationX: -CGFloat(W) / 2, y: -CGFloat(H) * 0.62).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: CGFloat(W) / 2, y: CGFloat(H) * 0.62)))
                .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        case "blur":
            let r = FxRenderer(tl)
            let frame = CGRect(x: 0, y: 0, width: W, height: H)
            guard let m = r.personMask(base) else { return base.clampedToExtent().applyingGaussianBlur(sigma: 12).cropped(to: frame) }
            let bl = base.clampedToExtent().applyingGaussianBlur(sigma: Double(W) * 0.03).cropped(to: frame)
            return base.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: bl, kCIInputMaskImageKey: m]).cropped(to: frame)
        default:
            var c = MotionCard(kind: kind, start: 0, end: 10, title: title)
            if kind == "documentario" { c.items = ["UM VÍDEO.", "ZERO APPS."]; c.highlight = "zero apps." }
            if kind == "vidro" { c.title = "7"; c.sub = "Reels"; c.items = ["Visualizações: 2,3 mi", "Agora: editando", "HD"] }
            if kind == "orbita" { c.items = ["Vídeo", "Legenda", "Áudio", "Capa"] }
            tl.cards = [c]
            return FxRenderer(tl).apply(base, t: 3)
        }
    }
    func active(_ t: Double) -> Bool { built.contains { t >= $0.card.start && t < $0.card.end } }

    // MARK: quadro

    static func ease(_ x: Double) -> Double { let v = max(0, min(1, x)); return 1 - pow(1 - v, 3) }
    private func alpha(_ i: CIImage, _ a: Double) -> CIImage { CardRenderer.alpha(i, a) }
    private func place(_ i: Img, center: CGPoint, scale s: CGFloat = 1, rotate r: CGFloat = 0) -> CIImage {
        i.img.transformed(by: CGAffineTransform(translationX: -i.size.width / 2, y: -i.size.height / 2)
            .concatenating(CGAffineTransform(rotationAngle: r)).concatenating(CGAffineTransform(scaleX: s, y: s))
            .concatenating(CGAffineTransform(translationX: center.x, y: center.y)))
    }

    /// máscara da pessoa (Vision) no tamanho do quadro
    func personMask(_ img: CIImage) -> CIImage? {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        let frame = CGRect(x: 0, y: 0, width: W, height: H)
        try? VNImageRequestHandler(ciImage: img.cropped(to: frame), options: [:]).perform([req])
        guard let mb = req.results?.first?.pixelBuffer else { return nil }
        var m = CIImage(cvPixelBuffer: mb)
        m = m.transformed(by: CGAffineTransform(scaleX: W / m.extent.width, y: H / m.extent.height)).applyingGaussianBlur(sigma: 1.5).cropped(to: frame)
        return m
    }

    func apply(_ img0: CIImage, t: Double) -> CIImage {
        guard let b = built.first(where: { t >= $0.card.start && t < $0.card.end }) else { return img0 }
        let frame = CGRect(x: 0, y: 0, width: W, height: H)
        let img = img0.cropped(to: frame)
        let u = t - b.card.start, left = b.card.end - t
        let e = Self.ease(u / 0.35) * min(1, left / 0.3)
        guard e > 0.002 else { return img }
        let mask = personMask(img) ?? CIImage(color: .black).cropped(to: frame)
        var person = img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: mask])
        var back = img
        var behind: [CIImage] = []
        var front: [CIImage] = []
        let c = b.card
        let accent = c.color.flatMap { CaptionRenderer.color(hex: $0) } ?? self.accent

        switch c.kind {
        case "holofote":
            let dark = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -1.6 * e]).applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - 0.5 * e])
            let spot = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: W / 2, y: H * 0.68), "inputRadius0": W * 0.05, "inputRadius1": W * 0.75,
                                                                       "inputColor0": CIColor(color: accent.withAlphaComponent(0.55 * e)), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!.cropped(to: frame)
            back = spot.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: dark])
            if let ti = b.title {
                // neon acende piscando
                let flick: Double = u < 0.08 ? 0 : u < 0.14 ? 1 : u < 0.2 ? 0.25 : u < 0.3 ? 1 : u < 0.36 ? 0.55 : 1
                let s = 1.06 - 0.06 * CGFloat(Self.ease(u / 0.6))
                behind.append(alpha(place(ti, center: CGPoint(x: W / 2, y: H * 0.7), scale: s), flick * min(1, left / 0.3)))
            }
        case "documentario":
            let bg = CIImage(color: CIColor(red: 0.04, green: 0.04, blue: 0.06)).cropped(to: frame)
            let glow = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": CIVector(x: W * 0.42, y: H * 0.62), "inputRadius0": W * 0.05, "inputRadius1": W * 0.7,
                                                                       "inputColor0": CIColor(color: accent.withAlphaComponent(0.85)), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!.cropped(to: frame)
            let newBack = glow.composited(over: bg)
            back = alpha(newBack, e).composited(over: img)
            let noir = person.applyingFilter("CIPhotoEffectNoir").applyingFilter("CIColorControls", parameters: [kCIInputContrastKey: 1.15])
            person = alpha(noir, e).composited(over: person)
            // frases grandes atrás de você, entrando uma a uma pela direita
            var y = H * 0.86
            for (k, l) in b.lines.enumerated() {
                let a = Self.ease((u - 0.25 - Double(k) * 0.28) / 0.35)
                if a > 0 {
                    let x = W - W * 0.05 - l.size.width / 2 + CGFloat(1 - a) * 60
                    behind.append(alpha(place(l, center: CGPoint(x: x, y: y - l.size.height / 2)), a * min(1, left / 0.3)))
                }
                y -= l.size.height * 0.98
            }
            if let s = b.sub { front.append(alpha(place(s, center: CGPoint(x: W / 2, y: H * 0.955)), e)) }
            if let (a0, a1) = b.follow, let cur = b.cursor {
                let bp = CGPoint(x: W * 0.7, y: H * 0.36)
                let appear = Self.ease((u - 0.8) / 0.3)
                let click = 1.6
                if appear > 0 {
                    let pressed = u > click && u < click + 0.15
                    let pill = u > click ? a1 : a0
                    front.append(alpha(place(pill, center: bp, scale: pressed ? 0.92 : 0.9 + 0.1 * CGFloat(appear)), appear * min(1, left / 0.3)))
                    let k = Self.ease((u - 1.0) / 0.55)
                    let cp = CGPoint(x: bp.x + W * 0.25 * CGFloat(1 - k) + a0.size.width * 0.18, y: bp.y - H * 0.08 * CGFloat(1 - k) - a0.size.height * 0.3)
                    if u > 1.0 && u < click + 0.7 { front.append(alpha(place(cur, center: cp, scale: pressed ? 0.85 : 1), min(1, (click + 0.7 - u) / 0.2))) }
                }
            }
        case "vidro":
            back = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.35 * e])
            let frosted = img.clampedToExtent().applyingGaussianBlur(sigma: 22).cropped(to: frame)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: 0.06, kCIInputSaturationKey: 1.3])
            for (k, w) in b.widgets.enumerated() {
                let a = Self.ease((u - 0.1 - Double(k) * 0.15) / 0.35) * min(1, left / 0.3)
                guard a > 0 else { continue }
                let bob = CGFloat(sin((u * 0.7 + Double(k) * 0.27) * 2 * .pi)) * H * 0.006
                let r = w.rect.offsetBy(dx: 0, dy: bob)
                let glass = frosted.transformed(by: CGAffineTransform(translationX: 0, y: -bob)).cropped(to: w.rect)
                    .applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: clear, kCIInputMaskImageKey: w.mask]).cropped(to: w.rect)
                    .transformed(by: CGAffineTransform(translationX: 0, y: bob))
                let content = w.content.img.transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
                let s = 0.85 + 0.15 * CGFloat(a)
                let both = content.composited(over: glass)
                let scaled = both.transformed(by: CGAffineTransform(translationX: -r.midX, y: -r.midY).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: r.midX, y: r.midY)))
                behind.append(alpha(scaled, a))
            }
        default:    // orbita
            back = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.5 * e])
            let n = b.phones.count
            let grow = Self.ease(u / 0.7)
            let cx = W / 2, cy = H * 0.43
            let rx = W * 0.43 * CGFloat(grow), ry = H * 0.05 * CGFloat(grow)
            for (k, seq) in b.phones.enumerated() {
                guard !seq.isEmpty else { continue }
                let ph = seq[Int(u * 6) % seq.count]          // o vídeo roda dentro da tela
                let th = 2 * Double.pi * Double(k) / Double(max(1, n)) + u * 0.9
                let z = sin(th)
                let p = CGPoint(x: cx + rx * CGFloat(cos(th)), y: cy - ry * CGFloat(z))
                let s = CGFloat(0.62 + 0.32 * (z + 1) / 2)
                var im = place(ph, center: p, scale: s, rotate: CGFloat(-cos(th)) * 0.14)
                if z < 0 { im = im.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: -0.7]) }
                let a = Self.ease((u - Double(k) * 0.08) / 0.4) * min(1, left / 0.3)
                if z < 0 { behind.append(alpha(im, a)) } else { front.append(alpha(im, a)) }
            }
            behind.sort { $0.extent.width < $1.extent.width }
            front.sort { $0.extent.width < $1.extent.width }
        }
        var out = back
        for l in behind { out = l.composited(over: out) }
        out = person.composited(over: out)
        for l in front { out = l.composited(over: out) }
        return out.cropped(to: frame)
    }

    // MARK: montagem

    /// quadros de um B-roll para rodar dentro da tela (vídeo: 10 quadros em ~2,5 s; imagem: 1)
    static func mediaFrames(_ path: String) -> [UIImage] {
        let ext = (path as NSString).pathExtension.lowercased()
        if ["jpg", "jpeg", "png", "heic", "webp", "gif"].contains(ext) { return UIImage(contentsOfFile: path).map { [$0] } ?? [] }
        let a = AVURLAsset(url: URL(fileURLWithPath: path))
        let gen = AVAssetImageGenerator(asset: a); gen.appliesPreferredTrackTransform = true; gen.maximumSize = CGSize(width: 360, height: 640)
        gen.requestedTimeToleranceBefore = .positiveInfinity; gen.requestedTimeToleranceAfter = .positiveInfinity
        var out: [UIImage] = []
        for k in 0..<10 {
            if let cg = try? gen.copyCGImage(at: CMTime(seconds: 0.25 * Double(k) + 0.1, preferredTimescale: 600), actualTime: nil) { out.append(UIImage(cgImage: cg)) }
        }
        if out.isEmpty, let ui = UIImage(contentsOfFile: path) { out = [ui] }
        return out
    }

    private func ci(_ size: CGSize, _ draw: (CGContext, CGSize) -> Void) -> Img {
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
        let ui = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in draw(ctx.cgContext, size) }
        return Img(img: ui.cgImage.map { CIImage(cgImage: $0) } ?? CIImage(color: .clear).cropped(to: CGRect(origin: .zero, size: size)), size: size)
    }
    private func anton(_ s: CGFloat) -> UIFont { CaptionRenderer.uiFont("Anton", size: s) }
    private func sym(_ n: String, _ size: CGFloat, _ c: UIColor) -> UIImage? {
        (UIImage(systemName: n, withConfiguration: UIImage.SymbolConfiguration(pointSize: size, weight: .bold)) ?? UIImage(systemName: "sparkles"))?.withTintColor(c, renderingMode: .alwaysOriginal)
    }
    /// texto numa linha, no maior tamanho que cabe
    private func fitLine(_ text: String, maxW: CGFloat, maxSize: CGFloat, font: (CGFloat) -> UIFont, attrs: [NSAttributedString.Key: Any] = [:]) -> (UIFont, CGSize) {
        var s = maxSize
        while s > 12 {
            let f = font(s)
            var a = attrs; a[.font] = f
            let w = (text as NSString).size(withAttributes: a).width
            if w <= maxW { return (f, CGSize(width: ceil(w), height: ceil(f.lineHeight))) }
            s *= 0.94
        }
        let f = font(12); return (f, CGSize(width: maxW, height: f.lineHeight))
    }
    private func colored(_ text: String, highlight: String, font f: UIFont, base: UIColor) -> NSAttributedString {
        let s = NSMutableAttributedString(string: text, attributes: [.font: f, .foregroundColor: base])
        let h = highlight.trimmingCharacters(in: .whitespaces)
        if !h.isEmpty, let r = text.range(of: h, options: [.caseInsensitive, .diacriticInsensitive]) { s.addAttribute(.foregroundColor, value: accent, range: NSRange(r, in: text)) }
        return s
    }

    private func build(_ c: MotionCard) -> Built {
        let accent = c.color.flatMap { CaptionRenderer.color(hex: $0) } ?? self.accent
        var b = Built(card: c)
        let acc = accent
        switch c.kind {
        case "holofote":
            let text = (c.title.isEmpty ? "Editto" : c.title).uppercased()
            let words = text.split(separator: " ").map(String.init)
            let lines: [String] = words.count >= 3 ? [words.prefix(words.count / 2).joined(separator: " "), words.suffix(words.count - words.count / 2).joined(separator: " ")] : [text]
            let fonts = lines.map { fitLine($0, maxW: W * 0.86, maxSize: W * 0.24, font: anton).0 }
            let f = fonts.min { $0.pointSize < $1.pointSize }!
            let lh = f.lineHeight * 0.95
            let size = CGSize(width: W, height: lh * CGFloat(lines.count) + W * 0.12)
            b.title = ci(size) { g, s in
                for pass in 0..<3 {
                    for (k, l) in lines.enumerated() {
                        let para = NSMutableParagraphStyle(); para.alignment = .center
                        let col: UIColor = pass == 2 ? UIColor(white: 1, alpha: 0.95) : acc
                        let a: [NSAttributedString.Key: Any] = [.font: f, .foregroundColor: col, .paragraphStyle: para]
                        g.saveGState()
                        g.setShadow(offset: .zero, blur: pass == 0 ? W * 0.06 : W * 0.02, color: acc.cgColor)
                        (l as NSString).draw(in: CGRect(x: 0, y: W * 0.06 + CGFloat(k) * lh - f.lineHeight * 0.05, width: s.width, height: f.lineHeight), withAttributes: a)
                        g.restoreGState()
                    }
                }
            }
        case "documentario":
            var lines = c.items.isEmpty ? [c.title] : c.items
            lines = lines.filter { !$0.isEmpty }.prefix(4).map { $0.uppercased() }
            if lines.isEmpty { lines = ["Editto"] }
            let maxS = W * 0.13
            let sizes = lines.map { fitLine($0, maxW: W * 0.6, maxSize: maxS, font: anton).0.pointSize }
            let fs = sizes.min() ?? maxS
            let f = anton(fs)
            for l in lines {
                let w = ceil((l as NSString).size(withAttributes: [.font: f]).width)
                let isHi = !c.highlight.isEmpty && l.range(of: c.highlight, options: [.caseInsensitive, .diacriticInsensitive]) != nil
                b.lines.append(ci(CGSize(width: w + 8, height: ceil(f.lineHeight))) { _, _ in
                    self.colored(l, highlight: isHi ? c.highlight.uppercased() : "", font: f, base: .white).draw(at: CGPoint(x: 4, y: 0))
                })
            }
            if !c.sub.isEmpty {
                let sf = UIFont.monospacedSystemFont(ofSize: W * 0.026, weight: .semibold)
                let t = c.sub.uppercased()
                let w = ceil((t as NSString).size(withAttributes: [.font: sf, .kern: W * 0.006]).width)
                b.sub = ci(CGSize(width: w + 4, height: ceil(sf.lineHeight))) { _, _ in
                    (t as NSString).draw(at: .zero, withAttributes: [.font: sf, .foregroundColor: UIColor(white: 1, alpha: 0.85), .kern: self.W * 0.006])
                }
            }
            let pf = UIFont.systemFont(ofSize: W * 0.042, weight: .bold)
            func pill(_ text: String, bg: UIColor, fg: UIColor) -> Img {
                let w = (text as NSString).size(withAttributes: [.font: pf]).width + W * 0.09
                return ci(CGSize(width: w, height: W * 0.1)) { g, s in
                    g.setFillColor(bg.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: s.height * 0.22).cgPath); g.fillPath()
                    (text as NSString).draw(at: CGPoint(x: self.W * 0.045, y: (s.height - pf.lineHeight) / 2), withAttributes: [.font: pf, .foregroundColor: fg])
                }
            }
            b.follow = (pill("Seguir", bg: UIColor(red: 0.0, green: 0.48, blue: 1, alpha: 1), fg: .white), pill("Seguindo", bg: UIColor(white: 0.93, alpha: 1), fg: .black))
            if let arrow = sym("cursorarrow", W * 0.07, .white) {
                b.cursor = ci(CGSize(width: W * 0.09, height: W * 0.09)) { g, s in
                    g.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: UIColor.black.cgColor)
                    arrow.draw(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.1, dy: s.width * 0.1))
                }
            }
        case "vidro":
            // até 4 widgets: número grande, gráfico, player e selo
            var items = c.items
            while items.count < 3 { items.append(["Visualizações: 2,3 mi", "Agora tocando: sua voz", "HD"][items.count]) }
            let rects: [CGRect] = [
                CGRect(x: W * 0.05, y: H * 0.6, width: W * 0.3, height: W * 0.3),
                CGRect(x: W * 0.05, y: H * 0.43, width: W * 0.36, height: W * 0.27),
                CGRect(x: W * 0.6, y: H * 0.66, width: W * 0.36, height: W * 0.2),
                CGRect(x: W * 0.74, y: H * 0.52, width: W * 0.19, height: W * 0.19),
            ]
            for (k, r) in rects.enumerated() {
                let rad = k == 3 ? r.width / 2 : r.width * 0.16
                let maskI = ci(r.size) { g, s in g.setFillColor(UIColor.white.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(origin: .zero, size: s), cornerRadius: rad).cgPath); g.fillPath() }
                let mask = maskI.img.transformed(by: CGAffineTransform(translationX: r.minX, y: r.minY))
                let pair = items.count > k - 1 && k > 0 ? items[k - 1] : ""
                let parts = pair.split(separator: ":", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                let label = parts.first ?? "", value = parts.count > 1 ? parts[1] : ""
                let content = ci(r.size) { g, s in
                    let path = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 1.5, dy: 1.5), cornerRadius: rad)
                    g.setFillColor(UIColor(white: 1, alpha: 0.14).cgColor); g.addPath(path.cgPath); g.fillPath()
                    g.setStrokeColor(UIColor(white: 1, alpha: 0.45).cgColor); g.setLineWidth(2); g.addPath(path.cgPath); g.strokePath()
                    let pad = s.width * 0.1
                    switch k {
                    case 0:
                        let big = c.title.isEmpty ? "7" : c.title
                        let (bf, _) = self.fitLine(big, maxW: s.width - 2 * pad, maxSize: s.height * 0.5, font: { UIFont.systemFont(ofSize: $0, weight: .heavy) })
                        (big as NSString).draw(at: CGPoint(x: pad, y: s.height * 0.12), withAttributes: [.font: bf, .foregroundColor: UIColor.white])
                        let lf = UIFont.systemFont(ofSize: s.height * 0.1, weight: .semibold)
                        (c.sub as NSString).draw(in: CGRect(x: pad, y: s.height * 0.68, width: s.width - 2 * pad, height: s.height * 0.3), withAttributes: [.font: lf, .foregroundColor: UIColor(white: 1, alpha: 0.85)])
                    case 1:
                        let lf = UIFont.systemFont(ofSize: s.height * 0.11, weight: .semibold)
                        (label as NSString).draw(at: CGPoint(x: pad, y: pad * 0.8), withAttributes: [.font: lf, .foregroundColor: UIColor(white: 1, alpha: 0.85)])
                        let vf = UIFont.systemFont(ofSize: s.height * 0.2, weight: .heavy)
                        (value as NSString).draw(at: CGPoint(x: pad, y: pad * 0.8 + lf.lineHeight), withAttributes: [.font: vf, .foregroundColor: UIColor.white])
                        let hs: [CGFloat] = [1, 0.5, 0.42, 0.36, 0.3, 0.22, 0.18]
                        let bw = (s.width - 2 * pad) / CGFloat(hs.count) * 0.7
                        for (j, h) in hs.enumerated() {
                            let bh = s.height * 0.34 * h
                            g.setFillColor((j == 0 ? acc : UIColor(white: 1, alpha: 0.6)).cgColor)
                            g.fill(CGRect(x: pad + CGFloat(j) * (s.width - 2 * pad) / CGFloat(hs.count), y: s.height - pad - bh, width: bw, height: bh))
                        }
                    case 2:
                        let isz = s.height * 0.42
                        g.setFillColor(acc.cgColor); g.addPath(UIBezierPath(roundedRect: CGRect(x: pad, y: pad, width: isz, height: isz), cornerRadius: isz * 0.22).cgPath); g.fillPath()
                        self.sym("music.note", isz * 0.5, .white)?.draw(in: CGRect(x: pad + isz * 0.22, y: pad + isz * 0.22, width: isz * 0.56, height: isz * 0.56))
                        let lf = UIFont.systemFont(ofSize: s.height * 0.15, weight: .bold)
                        (label as NSString).draw(in: CGRect(x: pad * 1.6 + isz, y: pad, width: s.width - isz - pad * 2.6, height: lf.lineHeight), withAttributes: [.font: lf, .foregroundColor: UIColor.white])
                        let sf = UIFont.systemFont(ofSize: s.height * 0.12, weight: .medium)
                        (value as NSString).draw(in: CGRect(x: pad * 1.6 + isz, y: pad + lf.lineHeight, width: s.width - isz - pad * 2.6, height: sf.lineHeight), withAttributes: [.font: sf, .foregroundColor: UIColor(white: 1, alpha: 0.75)])
                        g.setFillColor(UIColor(white: 1, alpha: 0.3).cgColor); g.fill(CGRect(x: pad, y: s.height * 0.78, width: s.width - 2 * pad, height: s.height * 0.05))
                        g.setFillColor(UIColor.white.cgColor); g.fill(CGRect(x: pad, y: s.height * 0.78, width: (s.width - 2 * pad) * 0.45, height: s.height * 0.05))
                    default:
                        let t = (label.isEmpty ? "HD" : label).uppercased()
                        let (bf, sz) = self.fitLine(t, maxW: s.width * 0.7, maxSize: s.height * 0.34, font: { UIFont.systemFont(ofSize: $0, weight: .black) })
                        g.setStrokeColor(UIColor(red: 0.2, green: 0.9, blue: 0.4, alpha: 1).cgColor); g.setLineWidth(s.width * 0.05)
                        g.strokeEllipse(in: CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.08, dy: s.width * 0.08))
                        (t as NSString).draw(at: CGPoint(x: (s.width - sz.width) / 2, y: (s.height - sz.height) / 2), withAttributes: [.font: bf, .foregroundColor: UIColor.white])
                    }
                }
                // o CGContext desenha de cima para baixo; o Core Image conta de baixo para cima (o recorte da máscara é simétrico)
                b.widgets.append((content, mask, r))
            }
        default:    // orbita
            var names = c.items.filter { !$0.isEmpty }
            if names.isEmpty { names = c.title.isEmpty ? ["Vídeo", "Ideia", "Dica"] : [c.title] }
            names = Array(names.prefix(5))
            let media = c.media ?? []
            let count = max(3, min(5, max(names.count, media.count)))
            let pw = W * 0.24, ph = pw * 1.9
            let tops: [UIColor] = [acc, UIColor(red: 0.25, green: 0.3, blue: 0.9, alpha: 1), UIColor(red: 0.1, green: 0.65, blue: 0.5, alpha: 1), UIColor(red: 0.85, green: 0.25, blue: 0.5, alpha: 1), UIColor(red: 0.95, green: 0.7, blue: 0.1, alpha: 1)]
            for k in 0..<count {
                let nm = k < names.count ? names[k] : ""
                let frames: [UIImage] = k < media.count ? Self.mediaFrames(media[k]) : []
                func phone(_ shot: UIImage?) -> Img {
                    ci(CGSize(width: pw, height: ph)) { g, s in
                        let outer = UIBezierPath(roundedRect: CGRect(origin: .zero, size: s).insetBy(dx: 2, dy: 2), cornerRadius: s.width * 0.16)
                        g.setFillColor(UIColor(white: 0.08, alpha: 1).cgColor); g.addPath(outer.cgPath); g.fillPath()
                        g.setStrokeColor(UIColor(white: 0.55, alpha: 1).cgColor); g.setLineWidth(3); g.addPath(outer.cgPath); g.strokePath()
                        let scr = CGRect(origin: .zero, size: s).insetBy(dx: s.width * 0.06, dy: s.width * 0.06)
                        g.saveGState(); g.addPath(UIBezierPath(roundedRect: scr, cornerRadius: s.width * 0.12).cgPath); g.clip()
                        if let shot {
                            let sc = max(scr.width / shot.size.width, scr.height / shot.size.height)
                            let w = shot.size.width * sc, h = shot.size.height * sc
                            shot.draw(in: CGRect(x: scr.midX - w / 2, y: scr.midY - h / 2, width: w, height: h))
                            let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.75).cgColor] as CFArray, locations: [0, 1])!
                            g.drawLinearGradient(gr, start: CGPoint(x: 0, y: scr.maxY - scr.height * 0.35), end: CGPoint(x: 0, y: scr.maxY), options: [])
                        } else {
                            let col = tops[k % tops.count]
                            let gr = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [col.cgColor, UIColor(white: 0.06, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
                            g.drawLinearGradient(gr, start: CGPoint(x: 0, y: scr.minY), end: CGPoint(x: 0, y: scr.maxY), options: [])
                            let isz = scr.width * 0.42
                            self.sym(MotionCards.iconFor(nm) == "sparkles" ? ["video.fill", "photo.fill", "sparkles", "play.fill", "star.fill"][k % 5] : MotionCards.iconFor(nm), isz * 0.7, .white)?
                                .draw(in: CGRect(x: scr.midX - isz / 2, y: scr.minY + scr.height * 0.25, width: isz, height: isz))
                        }
                        if !nm.isEmpty {
                            let f = UIFont.systemFont(ofSize: scr.width * 0.13, weight: .heavy)
                            let para = NSMutableParagraphStyle(); para.alignment = .center
                            (nm.uppercased() as NSString).draw(in: CGRect(x: scr.minX + 4, y: scr.maxY - f.lineHeight * 2.3, width: scr.width - 8, height: f.lineHeight * 2.2), withAttributes: [.font: f, .foregroundColor: UIColor.white, .paragraphStyle: para])
                        }
                        g.restoreGState()
                    }
                }
                b.phones.append(frames.isEmpty ? [phone(nil)] : frames.map { phone($0) })
            }
        }
        return b
    }
}
