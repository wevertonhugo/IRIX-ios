import AVFoundation
import CoreImage
import UIKit
import Vision

/// Execução do vídeo (porte de render.build_video_graph): cortes alinhados aos quadros, recorte que segue o rosto,
/// zoom (push-in, alternado, sutil), dissolves, cor (correção + visual + ajustes) e legendas/texto do gancho.
final class FrameRenderer {
    let tl: Timeline
    let outStarts: [Double]
    let orientation: CGImagePropertyOrientation
    let captions: CaptionRenderer
    let cards: CardRenderer
    let fx: FxRenderer
    let liveUI: LiveUIRenderer
    let overlays: OverlayRenderer
    let pack: PackFxRenderer
    let styles: StyleFxRenderer
    let context = CIContext(options: [.cacheIntermediates: false])
    let W: CGFloat, H: CGFloat
    let brollOrientation: [Int: CGImagePropertyOrientation]
    private var stills: [Int: CIImage] = [:]
    private var logoImage: CIImage?
    /// fundo trocado atrás da pessoa (qualquer vídeo): foto escolhida, já carregada
    private var bgPhoto: CIImage?
    private let lock = NSLock()

    /// trechos em que o vídeo desce por causa da faixa no topo (imagens próximas viram um trecho só, sem sobe-e-desce)
    private(set) var pushSpans: [(a: Double, b: Double, push: Double)] = []

    init(_ tl: Timeline, orientation: CGImagePropertyOrientation, brollOrientation: [Int: CGImagePropertyOrientation] = [:]) {
        self.tl = tl
        var spans: [(a: Double, b: Double, push: Double)] = []
        if tl.brollLayout == "topo" {
            for b in tl.broll.sorted(by: { $0.outStart < $1.outStart }) {
                let p = b.push ?? 0
                if let last = spans.last, b.outStart - last.b < 0.7 {
                    spans[spans.count - 1] = (last.a, max(last.b, b.outEnd), max(last.push, p))
                } else { spans.append((b.outStart, b.outEnd, p)) }
            }
        }
        for c in tl.cards ?? [] where c.push > 0.005 { spans.append((c.start, c.end, c.push)) }
        pushSpans = spans.filter { $0.push > 0 }
        self.outStarts = tl.clipOutStarts()
        self.orientation = orientation
        self.captions = CaptionRenderer(tl)
        self.cards = CardRenderer(tl)
        self.fx = FxRenderer(tl)
        self.liveUI = LiveUIRenderer(tl)
        self.overlays = OverlayRenderer(tl)
        self.pack = PackFxRenderer(tl)
        self.styles = StyleFxRenderer(tl)
        self.brollOrientation = brollOrientation
        W = CGFloat(tl.width); H = CGFloat(tl.height)
        if let bg = tl.bg, bg.hasPrefix("image:") {
            bgPhoto = CIImage(contentsOf: URL(fileURLWithPath: String(bg.dropFirst(6))), options: [.applyOrientationProperty: true])
        }
        if let lg = tl.logo, let img = CIImage(contentsOf: URL(fileURLWithPath: lg.file)) {
            let lw = max(8, CGFloat(lg.w) * W)
            let s = lw / img.extent.width
            var l = img.transformed(by: CGAffineTransform(scaleX: s, y: s))
            l = l.transformed(by: CGAffineTransform(translationX: CGFloat(lg.x) * W - l.extent.minX, y: H - CGFloat(lg.y) * H - l.extent.height - l.extent.minY))
            if lg.opacity < 0.999 { l = l.applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: CGFloat(lg.opacity))]) }
            logoImage = l
        }
    }

    /// preenche a tela inteira (recorte central)
    func fill(_ img: CIImage, zoom: CGFloat = 1) -> CIImage {
        var i = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let s = max(W / i.extent.width, H / i.extent.height) * zoom
        i = i.transformed(by: CGAffineTransform(scaleX: s, y: s))
        i = i.transformed(by: CGAffineTransform(translationX: (W - i.extent.width) / 2, y: (H - i.extent.height) / 2))
        return i.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// preenche um retângulo W×h (recorte central) com origem em (0,0)
    func fillRect(_ img: CIImage, w: CGFloat, h: CGFloat, zoom: CGFloat = 1) -> CIImage {
        var i = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        let s = max(w / i.extent.width, h / i.extent.height) * zoom
        i = i.transformed(by: CGAffineTransform(scaleX: s, y: s))
        i = i.transformed(by: CGAffineTransform(translationX: (w - i.extent.width) / 2, y: (h - i.extent.height) / 2))
        return i.cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
    }

    /// imagem bruta do B-roll j (cartão, foto ou quadro do vídeo)
    func brollSource(_ j: Int, _ buf: CVPixelBuffer?, w: CGFloat, h: CGFloat) -> CIImage? {
        let b = tl.broll[j]
        if b.kind == "word" || b.kind == "image" || b.kind == "versus" {
            lock.lock(); defer { lock.unlock() }
            if let s = stills[j] { return s }
            var im: CIImage? = nil
            if b.kind == "word" { im = Self.card(b.text ?? b.query, size: CGSize(width: w, height: h)).map { CIImage(cgImage: $0) } }
            else if b.kind == "versus" {
                let parts = (b.text ?? "A|B").components(separatedBy: "|")
                im = Self.versusCard(parts.first ?? "", parts.count > 1 ? parts[1] : "", b.file, b.file2 ?? "", size: CGSize(width: w, height: h)).map { CIImage(cgImage: $0) }
            }
            else { im = CIImage(contentsOf: URL(fileURLWithPath: b.file), options: [.applyOrientationProperty: true]) }
            if let im { stills = [j: im] }
            return im
        }
        guard let buf else { return nil }
        return CIImage(cvPixelBuffer: buf).oriented(brollOrientation[j] ?? .up)
    }

    /// quadro do B-roll: vídeo recortado para o formato, ou foto com zoom lento (Ken Burns)
    func brollImage(_ j: Int, _ buf: CVPixelBuffer?, t: Double) -> CIImage? {
        let b = tl.broll[j]
        let topo = tl.brollLayout == "topo"
        let w = W, h = topo ? (CGFloat(tl.brollBand) * H).rounded() : H
        guard let src = brollSource(j, buf, w: w, h: h) else { return nil }
        let since = t - b.outStart
        let p = max(0, min(1, since / max(0.1, b.outEnd - b.outStart)))
        var zoom: CGFloat = b.kind == "video" ? 1 : CGFloat(1 + (b.kind == "word" || b.kind == "versus" ? 0.04 : 0.08) * p)
        // entrada rápida: começa ampliado e borrado e assenta (como nos vídeos virais)
        let entry = topo || b.kind == "word" || b.kind == "versus" ? 0.16 : 0
        if since < entry { zoom *= CGFloat(1 + 0.2 * (1 - since / entry)) }
        var img = fillRect(src, w: w, h: h, zoom: zoom)
        if since < 0.12 && (topo || b.kind == "word" || b.kind == "versus") {
            img = img.clampedToExtent().applyingFilter("CIMotionBlur", parameters: ["inputRadius": 34 * (1 - since / 0.12), "inputAngle": Double.pi / 2])
                .cropped(to: CGRect(x: 0, y: 0, width: w, height: h))
        }
        if topo { img = img.transformed(by: CGAffineTransform(translationX: 0, y: H - h)) }
        return img
    }

    /// junta o B-roll com o vídeo: tela toda, ou faixa no topo que se desfaz em degradê sobre você
    func placeBroll(_ b: CIImage, over base: CIImage) -> CIImage {
        guard tl.brollLayout == "topo" else { return b.composited(over: base) }
        let h = (CGFloat(tl.brollBand) * H).rounded()
        let fade = h * 0.28
        let mask = CIFilter(name: "CILinearGradient", parameters: [
            "inputPoint0": CIVector(x: 0, y: H - h), "inputColor0": CIColor(red: 0, green: 0, blue: 0),
            "inputPoint1": CIVector(x: 0, y: H - h + fade), "inputColor1": CIColor(red: 1, green: 1, blue: 1)])!.outputImage!
            .cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        return b.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: base, kCIInputMaskImageKey: mask])
    }

    /// "A ou B": duas imagens lado a lado em painéis com borda de luz, nomes embaixo e "ou" no meio
    static func versusCard(_ a: String, _ b: String, _ fa: String, _ fb: String, size: CGSize) -> CGImage? {
        guard size.width > 10, size.height > 10 else { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 0.14, alpha: 1).cgColor, UIColor(white: 0.02, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            cg.drawRadialGradient(bg, startCenter: c, startRadius: 0, endCenter: c, endRadius: max(size.width, size.height) * 0.75, options: .drawsAfterEndLocation)
            let pad = size.width * 0.05, gap = size.width * 0.16
            let pw = (size.width - 2 * pad - gap) / 2, ph = min(size.height * 0.78, pw * 1.35)
            let py = (size.height - ph) / 2
            let glow = [UIColor(red: 0.2, green: 1, blue: 0.7, alpha: 1), UIColor(red: 1, green: 0.35, blue: 0.2, alpha: 1)]
            for (k, (word, file)) in [(a, fa), (b, fb)].enumerated() {
                let r = CGRect(x: pad + CGFloat(k) * (pw + gap), y: py, width: pw, height: ph)
                let path = UIBezierPath(roundedRect: r, cornerRadius: pw * 0.08)
                cg.saveGState()
                cg.setShadow(offset: .zero, blur: pw * 0.12, color: glow[k].withAlphaComponent(0.8).cgColor)
                UIColor(white: 0.08, alpha: 1).setFill(); path.fill()
                cg.restoreGState()
                cg.saveGState(); path.addClip()
                if !file.isEmpty, let ui = UIImage(contentsOfFile: file) {
                    let s = max(r.width / ui.size.width, r.height / ui.size.height)
                    let dw = ui.size.width * s, dh = ui.size.height * s
                    ui.draw(in: CGRect(x: r.midX - dw / 2, y: r.midY - dh / 2, width: dw, height: dh))
                    let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.clear.cgColor, UIColor.black.withAlphaComponent(0.75).cgColor] as CFArray, locations: [0.45, 1])!
                    cg.drawLinearGradient(shade, start: CGPoint(x: 0, y: r.minY), end: CGPoint(x: 0, y: r.maxY), options: [])
                }
                cg.restoreGState()
                glow[k].withAlphaComponent(0.9).setStroke(); path.lineWidth = max(2, pw * 0.012); path.stroke()
                // nome
                let para = NSMutableParagraphStyle(); para.alignment = .center
                var fs = ph * 0.14
                var font = CaptionRenderer.uiFont("Anton", size: fs)
                let txt = word.uppercased()
                while (txt as NSString).size(withAttributes: [.font: font]).width > pw * 0.9 && fs > 12 { fs *= 0.9; font = CaptionRenderer.uiFont("Anton", size: fs) }
                let th = (txt as NSString).size(withAttributes: [.font: font]).height
                let tr = CGRect(x: r.minX, y: file.isEmpty ? r.midY - th / 2 : r.maxY - th - ph * 0.05, width: pw, height: th)
                cg.saveGState(); cg.setShadow(offset: CGSize(width: 0, height: 2), blur: 6, color: UIColor.black.cgColor)
                (txt as NSString).draw(in: tr, withAttributes: [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: para])
                cg.restoreGState()
            }
            // "ou" no meio
            let ou = "ou" as NSString
            let of = CaptionRenderer.uiFont("Inter Black", size: gap * 0.62)
            let os = ou.size(withAttributes: [.font: of])
            cg.saveGState(); cg.setShadow(offset: .zero, blur: 12, color: UIColor.white.withAlphaComponent(0.5).cgColor)
            ou.draw(at: CGPoint(x: size.width / 2 - os.width / 2, y: size.height / 2 - os.height / 2), withAttributes: [.font: of, .foregroundColor: UIColor(white: 0.85, alpha: 1)])
            cg.restoreGState()
        }
        return img.cgImage
    }

    /// cartão com a palavra em letras grandes prateadas sobre fundo escuro
    static func card(_ text: String, size: CGSize) -> CGImage? {
        let word = text.uppercased().trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespaces))
        guard !word.isEmpty, size.width > 10, size.height > 10 else { return nil }
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let para = NSMutableParagraphStyle(); para.alignment = .center
        var fs = size.height * 0.46
        var font = CaptionRenderer.uiFont("Anton", size: fs)
        func attrs(_ f: UIFont, _ c: UIColor) -> [NSAttributedString.Key: Any] { [.font: f, .foregroundColor: c, .paragraphStyle: para, .kern: f.pointSize * 0.02] }
        while (word as NSString).size(withAttributes: attrs(font, .white)).width > size.width * 0.9 && fs > 20 {
            fs *= 0.92; font = CaptionRenderer.uiFont("Anton", size: fs)
        }
        let ts = (word as NSString).size(withAttributes: attrs(font, .white))
        let rect = CGRect(x: 0, y: (size.height - ts.height) / 2, width: size.width, height: ts.height)
        // letras com degradê prateado (texto desenhado e pintado só onde há letra)
        let letters = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; f.opaque = false; return f }()).image { ctx in
            (word as NSString).draw(in: rect, withAttributes: attrs(font, .white))
            let cg = ctx.cgContext
            cg.setBlendMode(.sourceIn)
            let cols = [UIColor(white: 1, alpha: 1), UIColor(white: 0.78, alpha: 1), UIColor(white: 0.52, alpha: 1), UIColor(white: 0.92, alpha: 1), UIColor(white: 0.6, alpha: 1)].map(\.cgColor) as CFArray
            let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: cols, locations: [0, 0.35, 0.5, 0.7, 1])!
            cg.drawLinearGradient(g, start: CGPoint(x: 0, y: rect.minY), end: CGPoint(x: 0, y: rect.maxY), options: [])
        }
        let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let cg = ctx.cgContext
            let bg = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor(white: 0.17, alpha: 1).cgColor, UIColor(white: 0.02, alpha: 1).cgColor] as CFArray, locations: [0, 1])!
            let c = CGPoint(x: size.width / 2, y: size.height / 2)
            cg.drawRadialGradient(bg, startCenter: c, startRadius: 0, endCenter: c, endRadius: max(size.width, size.height) * 0.75, options: .drawsAfterEndLocation)
            // relevo: sombra escura embaixo e brilho em cima
            cg.saveGState()
            cg.setShadow(offset: CGSize(width: 0, height: size.height * 0.018), blur: size.height * 0.04, color: UIColor.black.withAlphaComponent(0.95).cgColor)
            letters.draw(at: .zero)
            cg.restoreGState()
            cg.saveGState()
            cg.setShadow(offset: .zero, blur: size.height * 0.05, color: UIColor.white.withAlphaComponent(0.25).cgColor)
            letters.draw(at: .zero)
            cg.restoreGState()
        }
        return img.cgImage
    }

    /// quadro de um clipe no instante t (saída), já recortado/ampliado para o tamanho final
    func clipImage(_ raw: CVPixelBuffer, clip k: Int, t: Double) -> CIImage {
        let c = tl.clips[k]
        var img = CIImage(cvPixelBuffer: raw).oriented(orientation)
        img = img.transformed(by: CGAffineTransform(translationX: -img.extent.minX, y: -img.extent.minY))
        if let bg = tl.bg, !bg.isEmpty { img = replaceBackground(img, raw: raw, spec: bg) }
        if (tl.retouch ?? 0) > 0.01 || tl.faceLight == true { img = faceTouch(img, clip: tl.clips[k]) }
        let W0 = img.extent.width, H0 = img.extent.height
        var cr = TimelineBuilder.cropRect(tl, c)
        if cr.w <= 0 || cr.h <= 0 || abs(Double(W0) - Double(tl.sourceWidth)) > 2 {
            cr = CropRect(w: Double(W0), h: Double(H0), x: 0, y: 0)
        }
        let p = max(0, min(1, (t - outStarts[k]) / max(c.duration, 1e-3)))
        let z = c.zoomStart + (c.zoomEnd - c.zoomStart) * p
        let iw = Double(W) * z, ih = Double(H) * z
        let fx = c.focusX.map { ($0 * Double(W0) - cr.x) / cr.w } ?? 0.5
        let fy = c.focusY.map { ($0 * Double(H0) - cr.y) / cr.h }
        let x0 = max(0, min(iw - Double(W), iw * fx - Double(W) / 2))
        let y0 = fy.map { max(0, min(ih - Double(H), ih * $0 - Double(H) * tl.faceY)) } ?? (ih - Double(H)) * 0.4
        let sx = iw / cr.w, sy = ih / cr.h
        // origem do Core Image é embaixo: converte o recorte (feito com origem em cima)
        let tx = -cr.x * sx - x0
        let ty = Double(H) + y0 - (Double(H0) - cr.y) * sy
        let m = CGAffineTransform(a: sx, b: 0, c: 0, d: sy, tx: tx, ty: ty)
        return img.transformed(by: m).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// retoque da pele e luz no rosto: só numa região redonda em volta do rosto (o resto fica nítido)
    private func faceTouch(_ img: CIImage, clip c: Clip) -> CIImage {
        let ext = img.extent
        let fx = c.focusX ?? 0.5, fy = c.focusY ?? 0.35
        let center = CIVector(x: CGFloat(fx) * ext.width, y: ext.height - CGFloat(fy) * ext.height)
        let r = ext.width * 0.2
        guard let mask = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": center, "inputRadius0": r, "inputRadius1": r * 1.7,
                                                                          "inputColor0": CIColor(red: 1, green: 1, blue: 1), "inputColor1": CIColor(red: 0, green: 0, blue: 0)])?.outputImage?.cropped(to: ext) else { return img }
        var fx2 = img
        let k = CGFloat(max(0, min(1, tl.retouch ?? 0)))
        if k > 0.01 {
            // pele lisa: mistura com uma versão suavizada (tira manchas e poros) sem apagar os traços
            let soft = img.applyingFilter("CINoiseReduction", parameters: ["inputNoiseLevel": 0.03 + 0.05 * k, "inputSharpness": 0.25])
                .clampedToExtent().applyingGaussianBlur(sigma: Double(2 + 5 * k) * Double(ext.width / 1080)).cropped(to: ext)
            fx2 = soft.applyingFilter("CIDissolveTransition", parameters: [kCIInputTargetImageKey: img, kCIInputTimeKey: 1 - 0.6 * k]).cropped(to: ext)
        }
        if tl.faceLight == true {
            fx2 = fx2.applyingFilter("CIHighlightShadowAdjust", parameters: ["inputShadowAmount": 0.55, "inputHighlightAmount": 0.95])
                .applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.18])
                .applyingFilter("CITemperatureAndTint", parameters: ["inputNeutral": CIVector(x: 6500, y: 0), "inputTargetNeutral": CIVector(x: 6200, y: 0)])
                .cropped(to: ext)
        }
        return fx2.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: img, kCIInputMaskImageKey: mask]).cropped(to: ext)
    }

    /// separa a pessoa do fundo (Vision) e troca o fundo: desfocado, cor lisa ou foto
    private func replaceBackground(_ img: CIImage, raw: CVPixelBuffer, spec: String) -> CIImage {
        let req = VNGeneratePersonSegmentationRequest()
        req.qualityLevel = .balanced
        req.outputPixelFormat = kCVPixelFormatType_OneComponent8
        try? VNImageRequestHandler(cvPixelBuffer: raw, options: [:]).perform([req])
        guard let mb = req.results?.first?.pixelBuffer else { return img }
        let ext = img.extent
        var mask = CIImage(cvPixelBuffer: mb).oriented(orientation)
        mask = mask.transformed(by: CGAffineTransform(translationX: -mask.extent.minX, y: -mask.extent.minY))
        mask = mask.transformed(by: CGAffineTransform(scaleX: ext.width / mask.extent.width, y: ext.height / mask.extent.height))
            .applyingGaussianBlur(sigma: 2).cropped(to: ext)
        let back: CIImage
        if spec == "blur" {
            back = img.clampedToExtent().applyingGaussianBlur(sigma: 28).cropped(to: ext)
        } else if spec.hasPrefix("color:"), let c = CaptionRenderer.color(hex: String(spec.dropFirst(6))) {
            back = CIImage(color: CIColor(color: c)).cropped(to: ext)
        } else if let bi = bgPhoto {
            let s = max(ext.width / bi.extent.width, ext.height / bi.extent.height)
            var b = bi.transformed(by: CGAffineTransform(translationX: -bi.extent.minX, y: -bi.extent.minY)).transformed(by: CGAffineTransform(scaleX: s, y: s))
            b = b.transformed(by: CGAffineTransform(translationX: (ext.width - b.extent.width) / 2, y: (ext.height - b.extent.height) / 2))
            back = b.cropped(to: ext)
        } else { return img }
        return img.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: back, kCIInputMaskImageKey: mask]).cropped(to: ext)
    }

    func grade(_ input: CIImage) -> CIImage { Self.applyGrade(input, tl.grade, W: W, H: H) }

    static func applyGrade(_ input: CIImage, _ g: Grade, W: CGFloat, H: CGFloat) -> CIImage {
        var img = input
        if abs(g.gamma - 1) > 1e-3 { img = img.applyingFilter("CIGammaAdjust", parameters: ["inputPower": 1 / g.gamma]) }
        if abs(g.saturation - 1) > 1e-3 || abs(g.contrast - 1) > 1e-3 {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": g.saturation, "inputContrast": g.contrast, "inputBrightness": 0])
        }
        switch g.look {
        case "cinematic":
            // sombras levemente frias, altas luzes quentes, menos saturação, mais contraste e vinheta suave
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1.02, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0.97, w: 0),
                                                                    "inputBiasVector": CIVector(x: -0.01, y: -0.003, z: 0.012, w: 0)])
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0.94, "inputContrast": 1.04, "inputBrightness": 0])
            img = img.applyingFilter("CIVignette", parameters: ["inputIntensity": 0.45, "inputRadius": Double(max(W, H)) / 1.4])
        case "vivid":
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 1.15, "inputContrast": 1.07, "inputBrightness": 0])
            img = img.applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.35])
        case "bw":
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.08, "inputBrightness": 0])
        default: break
        }
        if abs(g.userBrightness) > 1e-3 || abs(g.userContrast - 1) > 1e-3 || abs(g.userSaturation - 1) > 1e-3 {
            img = img.applyingFilter("CIColorControls", parameters: ["inputSaturation": g.userSaturation, "inputContrast": g.userContrast, "inputBrightness": g.userBrightness])
        }
        let tk = g.userTemperature
        if abs(tk) > 1e-3 {
            img = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 1 + 0.10 * tk, y: 0, z: 0, w: 0),
                                                                    "inputGVector": CIVector(x: 0, y: 1 + 0.02 * tk, z: 0, w: 0),
                                                                    "inputBVector": CIVector(x: 0, y: 0, z: 1 - 0.10 * tk, w: 0)])
        }
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// quanto o vídeo está descido no instante t (sobe e desce suave, 0,22 s)
    func pushAt(_ t: Double) -> CGFloat {
        var best = 0.0
        for s in pushSpans {
            let r = 0.22
            guard t > s.a - r && t < s.b + r else { continue }
            var e = 1.0
            if t < s.a { e = (t - (s.a - r)) / r } else if t > s.b { e = 1 - (t - s.b) / r }
            e = e * e * (3 - 2 * e)
            best = max(best, e * s.push)
        }
        return CGFloat(best) * H
    }

    func compose(_ layers: [(Int, CVPixelBuffer)], t: Double, dissolve: (Int, Int, Double)?, broll: Int? = nil, brollBuffer: CVPixelBuffer? = nil) -> CIImage {
        let black = CIImage(color: .black).cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
        var img: CIImage
        if let d = dissolve, let a = layers.first(where: { $0.0 == d.0 }), let b = layers.first(where: { $0.0 == d.1 }) {
            let ia = clipImage(a.1, clip: a.0, t: t), ib = clipImage(b.1, clip: b.0, t: t)
            let f = CIFilter(name: "CIDissolveTransition")!
            f.setValue(ia, forKey: kCIInputImageKey)
            f.setValue(ib, forKey: kCIInputTargetImageKey)
            f.setValue(d.2, forKey: kCIInputTimeKey)
            img = f.outputImage ?? ib
        } else if let l = layers.first(where: { $0.0 >= 0 }) ?? layers.first {
            img = clipImage(l.1, clip: l.0, t: t)
            if l.0 >= 0 { img = cutTransition(img, clip: l.0, t: t) }
        } else {
            img = black
        }
        let push = pushAt(t)
        if push > 0.5 {
            // o vídeo desce; o espaço que abre em cima é preenchido com o próprio quadro desfocado (fica sob a faixa)
            let frame = CGRect(x: 0, y: 0, width: W, height: H)
            let back = img.composited(over: black).clampedToExtent().applyingGaussianBlur(sigma: 30).cropped(to: frame)
                .applyingFilter("CIColorControls", parameters: [kCIInputBrightnessKey: -0.12])
            img = img.composited(over: black).transformed(by: CGAffineTransform(translationX: 0, y: -push)).cropped(to: frame).composited(over: back)
        }
        if let j = broll, let mode = tl.broll[j].react {
            if let src = brollSource(j, brollBuffer, w: W, h: H) { img = reactLayout(src, person: img.composited(over: black), mode: mode) }
        } else if let j = broll, let b = brollImage(j, brollBuffer, t: t) { img = placeBroll(b, over: img.composited(over: black)) }
        let preGrade = img.composited(over: black)
        img = grade(preGrade)
        if !pack.isEmpty, pack.active(t) { img = pack.apply(img, t: t) }
        if !styles.isEmpty, styles.active(t) { img = styles.apply(img, t: t) }
        if !fx.isEmpty, broll == nil, fx.active(t) { img = fx.apply(img, t: t) }
        if !overlays.isEmpty, overlays.active(t) { img = overlays.apply(img, raw: preGrade, t: t) }
        if !liveUI.isEmpty { img = liveUI.apply(img, t: t) }
        if let lg = logoImage, t >= (tl.title?.hideLogoUntil ?? -1) { img = lg.composited(over: img) }
        if let hex = tl.progressBar, tl.duration > 0 {
            // barra de progresso no topo
            let bh = max(6, (H * 0.007).rounded())
            let c = CaptionRenderer.color(hex: hex) ?? .white
            let track = CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.22)).cropped(to: CGRect(x: 0, y: H - bh, width: W, height: bh))
            let bar = CIImage(color: CIColor(color: c)).cropped(to: CGRect(x: 0, y: H - bh, width: W * CGFloat(max(0, min(1, t / tl.duration))), height: bh))
            img = bar.composited(over: track.composited(over: img))
        }
        if let cv = cards.overlay(at: t) { img = cv.composited(over: img) }
        if let ov = captions.overlay(at: t) { img = ov.composited(over: img) }
        return img.cropped(to: CGRect(x: 0, y: 0, width: W, height: H))
    }

    /// transição no começo do trecho: clarão, zoom rápido ou glitch (um quadro só, sem precisar sobrepor)
    func cutTransition(_ img: CIImage, clip k: Int, t: Double) -> CIImage {
        let c = tl.clips[k]
        let kind = c.transitionIn
        guard ["flash", "zoom", "glitch", "pontos", "cor", "chicote", "zoomblur", "anel", "pb"].contains(kind) else { return img }
        let d = max(0.08, c.transitionDur)
        let since = t - outStarts[k]
        guard since >= 0, since < d else { return img }
        let p = CGFloat(1 - since / d)          // 1 → 0
        let frame = CGRect(x: 0, y: 0, width: W, height: H)
        let tcol = CaptionRenderer.color(hex: tl.transitionColor ?? tl.cardColor ?? MotionCards.defaultColor) ?? .orange
        switch kind {
        case "zoomblur":
            // entra de perto, com desfoque de movimento forte
            let s = 1 + 0.55 * p * p
            let z = img.transformed(by: CGAffineTransform(translationX: -W / 2, y: -H * 0.6).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: W / 2, y: H * 0.6)))
            return z.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: CIVector(x: W / 2, y: H * 0.6), kCIInputAmountKey: 60 * p]).cropped(to: frame)
        case "anel":
            // anel de luz que se abre do centro na cor escolhida
            let k = 1 - p
            // nasce em volta do rosto
            let fc = CIVector(x: W / 2, y: H * (1 - CGFloat(tl.faceY)))
            let r = W * 0.22 + max(W, H) * 0.6 * k
            let cc = CIColor(color: tcol)
            let ring = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": fc, "inputRadius0": r * 0.86, "inputRadius1": r,
                                                                       "inputColor0": CIColor(red: 0, green: 0, blue: 0, alpha: 0), "inputColor1": CIColor(red: cc.red, green: cc.green, blue: cc.blue, alpha: p)])!.outputImage!
            let outer = CIFilter(name: "CIRadialGradient", parameters: ["inputCenter": fc, "inputRadius0": r, "inputRadius1": r * 1.12,
                                                                        "inputColor0": CIColor(red: cc.red, green: cc.green, blue: cc.blue, alpha: p), "inputColor1": CIColor(red: 0, green: 0, blue: 0, alpha: 0)])!.outputImage!
            let glow = ring.applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: outer]).cropped(to: frame)
            let lit = img.applyingFilter("CIExposureAdjust", parameters: [kCIInputEVKey: 0.6 * p])
            return glow.applyingFilter("CIScreenBlendMode", parameters: [kCIInputBackgroundImageKey: lit]).cropped(to: frame)
        case "pb":
            // começa em preto e branco com contraste e ganha cor
            return img.applyingFilter("CIColorControls", parameters: [kCIInputSaturationKey: 1 - p, kCIInputContrastKey: 1 + 0.25 * p]).cropped(to: frame)
        case "pontos":
            // a imagem chega em pontinhos e vai se formando
            let sc = max(1, 70 * p * p)
            let px = img.clampedToExtent().applyingFilter("CIPixellate", parameters: [kCIInputCenterKey: CIVector(x: W / 2, y: H / 2), kCIInputScaleKey: sc]).cropped(to: frame)
            let dots = px.applyingFilter("CIDotScreen", parameters: [kCIInputCenterKey: CIVector(x: W / 2, y: H / 2), kCIInputWidthKey: max(2, sc), kCIInputSharpnessKey: 0.7, kCIInputAngleKey: 0])
                .applyingFilter("CIMultiplyCompositing", parameters: [kCIInputBackgroundImageKey: px]).cropped(to: frame)
            return p > 0.15 ? dots : px
        case "flash":
            return CIImage(color: CIColor(red: 1, green: 1, blue: 1, alpha: 0.85 * p)).cropped(to: frame).composited(over: img)
        case "chicote":
            // passada rápida de câmera: a imagem chega deslizando, borrada na direção do movimento
            let dx = W * 0.35 * p * p
            let moved = img.clampedToExtent().transformed(by: CGAffineTransform(translationX: dx, y: 0))
            return moved.applyingFilter("CIMotionBlur", parameters: [kCIInputRadiusKey: 70 * p, kCIInputAngleKey: 0]).cropped(to: frame)
        case "cor":
            let col = CIColor(color: tcol)
            return CIImage(color: CIColor(red: col.red, green: col.green, blue: col.blue, alpha: min(1, 1.1 * p))).cropped(to: frame).composited(over: img)
        case "zoom":
            let s = 1 + 0.18 * p
            let z = img.transformed(by: CGAffineTransform(translationX: -W / 2, y: -H / 2).concatenating(CGAffineTransform(scaleX: s, y: s)).concatenating(CGAffineTransform(translationX: W / 2, y: H / 2)))
            return z.clampedToExtent().applyingFilter("CIZoomBlur", parameters: [kCIInputCenterKey: CIVector(x: W / 2, y: H / 2), kCIInputAmountKey: 24 * p]).cropped(to: frame)
        default:
            // glitch: canais deslocados e faixa deslizando
            let off = 22 * p
            let r = img.applyingFilter("CIColorMatrix", parameters: ["inputGVector": CIVector(x: 0, y: 0, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .transformed(by: CGAffineTransform(translationX: off, y: 0))
            let gb = img.applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 0, y: 0, z: 0, w: 0)])
                .transformed(by: CGAffineTransform(translationX: -off, y: 0))
            let mixed = r.applyingFilter("CIAdditionCompositing", parameters: [kCIInputBackgroundImageKey: gb]).cropped(to: frame)
            let band = CGRect(x: 0, y: H * 0.35, width: W, height: H * 0.12)
            let slid = img.transformed(by: CGAffineTransform(translationX: 40 * p, y: 0)).cropped(to: band)
            return slid.composited(over: mixed)
        }
    }

    /// reagir: o conteúdo ocupa a tela e você aparece num quadro (pip) ou na metade de baixo (split)
    func reactLayout(_ src: CIImage, person: CIImage, mode: String) -> CIImage {
        let frame = CGRect(x: 0, y: 0, width: W, height: H)
        if mode == "split" {
            let half = (H / 2).rounded()
            let top = fillRect(src, w: W, h: half, zoom: 1).transformed(by: CGAffineTransform(translationX: 0, y: H - half))
            // você: a faixa do meio do seu quadro (onde fica o rosto) vai para a metade de baixo
            let band = person.cropped(to: CGRect(x: 0, y: H * 0.5 - half / 2 + H * 0.08, width: W, height: half))
                .transformed(by: CGAffineTransform(translationX: 0, y: -(H * 0.5 - half / 2 + H * 0.08)))
            let line = CIImage(color: CIColor(red: 1, green: 1, blue: 1)).cropped(to: CGRect(x: 0, y: half - 3, width: W, height: 6))
            return line.composited(over: top.composited(over: band)).cropped(to: frame)
        }
        let back = fillRect(src, w: W, h: H, zoom: 1)
        let pw = (W * 0.36).rounded(), ph = (pw * 1.3).rounded()
        // recorte do seu quadro em volta do rosto (região alta do quadro)
        let cy = H * (1 - CGFloat(tl.faceY)) - ph * 1.25 / 2
        let crop = person.cropped(to: CGRect(x: (W - pw * 1.25) / 2, y: max(0, cy), width: pw * 1.25, height: ph * 1.25))
        let small = crop.transformed(by: CGAffineTransform(translationX: -crop.extent.minX, y: -crop.extent.minY))
            .transformed(by: CGAffineTransform(scaleX: 1 / 1.25, y: 1 / 1.25))
        let x = W - pw - W * 0.04, y = H - ph - H * 0.11
        let rr = CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: CGRect(x: 0, y: 0, width: pw, height: ph)),
                                                                            "inputRadius": pw * 0.08, "inputColor": CIColor(red: 1, green: 1, blue: 1)])?.outputImage
        var pip = small.cropped(to: CGRect(x: 0, y: 0, width: pw, height: ph))
        if let rr { pip = pip.applyingFilter("CIBlendWithMask", parameters: [kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: pip.extent), kCIInputMaskImageKey: rr]) }
        let border = CIFilter(name: "CIRoundedRectangleGenerator", parameters: ["inputExtent": CIVector(cgRect: CGRect(x: -6, y: -6, width: pw + 12, height: ph + 12)),
                                                                                "inputRadius": pw * 0.08 + 6, "inputColor": CIColor(red: 1, green: 1, blue: 1)])?.outputImage
        var out = back
        if let border { out = border.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: out) }
        out = pip.transformed(by: CGAffineTransform(translationX: x, y: y)).composited(over: out)
        return out.cropped(to: frame)
    }
}

final class IrixInstruction: NSObject, AVVideoCompositionInstructionProtocol {
    let timeRange: CMTimeRange
    let enablePostProcessing = false
    let containsTweening = true
    let requiredSourceTrackIDs: [NSValue]?
    let passthroughTrackID = kCMPersistentTrackID_Invalid
    let layers: [(clip: Int, track: CMPersistentTrackID)]
    let dissolveFrom: Int?
    let dissolveStart: Double
    let dissolveDur: Double
    let renderer: FrameRenderer
    let broll: Int?
    let brollTrack: CMPersistentTrackID?

    init(range: CMTimeRange, layers: [(clip: Int, track: CMPersistentTrackID)], dissolveFrom: Int?, dissolveStart: Double, dissolveDur: Double, renderer: FrameRenderer,
         broll: Int? = nil, brollTrack: CMPersistentTrackID? = nil) {
        self.broll = broll
        self.brollTrack = brollTrack
        self.timeRange = range
        self.layers = layers
        self.requiredSourceTrackIDs = layers.map { NSNumber(value: $0.track) }
        self.dissolveFrom = dissolveFrom
        self.dissolveStart = dissolveStart
        self.dissolveDur = dissolveDur
        self.renderer = renderer
    }
}

final class IrixCompositor: NSObject, AVVideoCompositing {
    let sourcePixelBufferAttributes: [String: Any]? = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    let requiredPixelBufferAttributesForRenderContext: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
    private let queue = DispatchQueue(label: "irix.compositor", qos: .userInitiated)
    func renderContextChanged(_ newRenderContext: AVVideoCompositionRenderContext) {}

    func startRequest(_ request: AVAsynchronousVideoCompositionRequest) {
        queue.async {
            autoreleasepool {
                guard let ins = request.videoCompositionInstruction as? IrixInstruction,
                      let out = request.renderContext.newPixelBuffer() else {
                    request.finish(with: NSError(domain: "EdittoKEEP", code: 1)); return
                }
                let t = request.compositionTime.seconds
                var layers: [(Int, CVPixelBuffer)] = []
                for l in ins.layers where l.clip >= 0 { if let b = request.sourceFrame(byTrackID: l.track) { layers.append((l.clip, b)) } }
                let bBuf = ins.brollTrack.flatMap { request.sourceFrame(byTrackID: $0) }
                var dis: (Int, Int, Double)? = nil
                if let from = ins.dissolveFrom, let to = ins.layers.filter({ $0.clip >= 0 }).last?.clip {
                    dis = (from, to, max(0, min(1, (t - ins.dissolveStart) / max(ins.dissolveDur, 1e-3))))
                }
                let img = ins.renderer.compose(layers, t: t, dissolve: dis, broll: ins.broll, brollBuffer: bBuf)
                ins.renderer.context.render(img, to: out, bounds: CGRect(x: 0, y: 0, width: ins.renderer.W, height: ins.renderer.H),
                                            colorSpace: CGColorSpace(name: CGColorSpace.sRGB))
                request.finish(withComposedVideoFrame: out)
            }
        }
    }

    func cancelAllPendingVideoCompositionRequests() {}
}

final class CompositionChecker: NSObject, AVVideoCompositionValidationHandling {
    var problems: [String] = []
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidValueForKey key: String) -> Bool { problems.append("valor inválido \(key)"); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingEmptyTimeRange timeRange: CMTimeRange) -> Bool { problems.append(String(format: "trecho vazio %.3f-%.3f", timeRange.start.seconds, timeRange.end.seconds)); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTimeRangeIn videoCompositionInstruction: any AVVideoCompositionInstructionProtocol) -> Bool { problems.append(String(format: "instrução com tempo inválido %.3f-%.3f", videoCompositionInstruction.timeRange.start.seconds, videoCompositionInstruction.timeRange.end.seconds)); return true }
    func videoComposition(_ videoComposition: AVVideoComposition, shouldContinueValidatingAfterFindingInvalidTrackIDIn videoCompositionInstruction: any AVVideoCompositionInstructionProtocol, layerInstruction: AVVideoCompositionLayerInstruction, asset: AVAsset) -> Bool { problems.append("faixa inválida"); return true }
}

enum VideoRenderer {
    static func orientation(_ t: CGAffineTransform) -> CGImagePropertyOrientation {
        if t.a == 0 && t.b == 1 && t.c == -1 && t.d == 0 { return .right }
        if t.a == 0 && t.b == -1 && t.c == 1 && t.d == 0 { return .left }
        if t.a == -1 && t.b == 0 && t.c == 0 && t.d == -1 { return .down }
        return .up
    }

    /// alinha cortes à grade de quadros (áudio e vídeo com a mesma duração) e garante dissolves possíveis
    static func snap(_ tl: inout Timeline) {
        let f = tl.fps > 1 ? tl.fps : 30
        for i in tl.clips.indices {
            tl.clips[i].srcIn = max(0, (tl.clips[i].srcIn * f).rounded() / f)
            tl.clips[i].srcOut = max(tl.clips[i].srcIn + 1 / f, (tl.clips[i].srcOut * f).rounded() / f)
            if tl.clips[i].transitionIn == "dissolve" {
                tl.clips[i].transitionDur = max(1, (tl.clips[i].transitionDur * f).rounded()) / f
                let prev = i > 0 ? tl.clips[i - 1].duration : 0
                if i == 0 || tl.clips[i].transitionDur >= min(prev, tl.clips[i].duration) * 0.5 { tl.clips[i].transitionIn = "cut"; tl.clips[i].transitionDur = 0 }
            }
        }
    }

    static func export(_ tlIn: Timeline, source: URL, audio: URL, to out: URL, progress: @escaping (Double) -> Void) async throws -> Timeline {
        let (comp, vc, tl, compEnd) = try await build(tlIn, source: source, audio: audio)
        try? FileManager.default.removeItem(at: out)
        guard let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("exportador indisponível") }
        exp.videoComposition = vc
        exp.outputURL = out
        exp.outputFileType = .mp4
        exp.shouldOptimizeForNetworkUse = true
        exp.timeRange = CMTimeRange(start: .zero, duration: compEnd)
        let poll = Task {
            while !Task.isCancelled {
                progress(Double(exp.progress))
                try? await Task.sleep(nanoseconds: 250_000_000)
            }
        }
        defer { poll.cancel() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exp.exportAsynchronously { c.resume() } }
        guard exp.status == .completed else { throw IrixError.export(exp.error?.localizedDescription ?? "status \(exp.status.rawValue)") }
        return tl
    }

    /// acelera o vídeo pronto (imagem e som juntos; a voz mantém o tom)
    static func changeSpeed(_ src: URL, to out: URL, speed: Double, progress: @escaping (Double) -> Void) async throws {
        let asset = AVURLAsset(url: src)
        let dur = try await asset.load(.duration)
        let comp = AVMutableComposition()
        let full = CMTimeRange(start: .zero, duration: dur)
        for type in [AVMediaType.video, .audio] {
            for t in try await asset.loadTracks(withMediaType: type) {
                guard let ct = comp.addMutableTrack(withMediaType: type, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
                try ct.insertTimeRange(full, of: t, at: .zero)
                if type == .video { ct.preferredTransform = try await t.load(.preferredTransform) }
            }
        }
        comp.scaleTimeRange(full, toDuration: CMTimeMultiplyByFloat64(dur, multiplier: 1 / speed))
        try? FileManager.default.removeItem(at: out)
        guard let exp = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("exportador indisponível") }
        exp.outputURL = out
        exp.outputFileType = .mp4
        exp.shouldOptimizeForNetworkUse = true
        exp.audioTimePitchAlgorithm = .spectral
        let poll = Task { while !Task.isCancelled { progress(Double(exp.progress)); try? await Task.sleep(nanoseconds: 250_000_000) } }
        defer { poll.cancel() }
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in exp.exportAsynchronously { c.resume() } }
        guard exp.status == .completed else { throw IrixError.export(exp.error?.localizedDescription ?? "status \(exp.status.rawValue)") }
    }

    /// pré-visualização ao vivo: a mesma montagem do vídeo final, tocando direto no player (sem gerar arquivo).
    /// Sem `audio`, usa o som original de cada trecho.
    static func previewItem(_ tl: Timeline, source: URL, audio: URL?) async throws -> AVPlayerItem {
        let (comp, vc, _, _) = try await build(tl, source: source, audio: audio)
        let item = AVPlayerItem(asset: comp)
        item.videoComposition = vc
        return item
    }

    static func build(_ tlIn: Timeline, source: URL, audio: URL?) async throws -> (AVMutableComposition, AVMutableVideoComposition, Timeline, CMTime) {
        var tl = tlIn
        snap(&tl)
        let asset = AVURLAsset(url: source)
        guard let vSrc = try await asset.loadTracks(withMediaType: .video).first else { throw IrixError.noVideo }
        let transform = try await vSrc.load(.preferredTransform)
        let assetDur = try await asset.load(.duration)
        let comp = AVMutableComposition()
        guard let t0 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let t1 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aT = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw IrixError.export("faixas") }
        let tracks = [t0, t1]
        let ts: CMTimeScale = 6000
        let starts = tl.clipOutStarts()
        var trackOf: [Int] = []
        var lastEnd = [-1.0, -1.0]
        for (k, c) in tl.clips.enumerated() {
            // alterna as faixas só quando há dissolve; cortes secos ficam na mesma faixa
            var tr = k == 0 ? 0 : trackOf[k - 1]
            if c.transitionIn == "dissolve" { tr = 1 - tr }
            if lastEnd[tr] > starts[k] + 1e-4 { tr = 1 - tr }
            trackOf.append(tr)
            let srcEnd = min(c.srcOut, assetDur.seconds)
            let range = CMTimeRange(start: CMTime(seconds: c.srcIn, preferredTimescale: ts), end: CMTime(seconds: srcEnd, preferredTimescale: ts))
            try tracks[tr].insertTimeRange(range, of: vSrc, at: CMTime(seconds: starts[k], preferredTimescale: ts))
            lastEnd[tr] = starts[k] + (srcEnd - c.srcIn)
        }
        let total = CMTime(seconds: tl.duration, preferredTimescale: ts)
        if let audio {
            let audioAsset = AVURLAsset(url: audio)
            if let aSrc = try await audioAsset.loadTracks(withMediaType: .audio).first {
                let ad = try await audioAsset.load(.duration)
                try aT.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(ad, total)), of: aSrc, at: .zero)
            }
        } else if let aSrc = try await asset.loadTracks(withMediaType: .audio).first {
            var lastA = -1.0
            for (k, c) in tl.clips.enumerated() where starts[k] >= lastA - 1e-4 {
                let srcEnd = min(c.srcOut, assetDur.seconds)
                guard srcEnd > c.srcIn else { continue }
                try? aT.insertTimeRange(CMTimeRange(start: CMTime(seconds: c.srcIn, preferredTimescale: ts), end: CMTime(seconds: srcEnd, preferredTimescale: ts)), of: aSrc, at: CMTime(seconds: starts[k], preferredTimescale: ts))
                lastA = starts[k] + (srcEnd - c.srcIn)
            }
        }

        // B-roll em vídeo: uma faixa própria; fotos entram direto no compositor
        var brollTrack: AVMutableCompositionTrack? = nil
        var brollOrient: [Int: CGImagePropertyOrientation] = [:]
        var brollLast = -1.0
        for (j, bi) in tl.broll.enumerated() where bi.kind == "video" {
            let a = AVURLAsset(url: URL(fileURLWithPath: bi.file))
            guard let bt = try? await a.loadTracks(withMediaType: .video).first, bi.outStart >= brollLast - 1e-4 else { continue }
            let bd = (try? await a.load(.duration).seconds) ?? 0
            let len = min(bi.outEnd - bi.outStart, max(0, bd - bi.srcIn))
            guard len > 0.2 else { continue }
            if brollTrack == nil { brollTrack = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) }
            if bi.react != nil && bd > 0.5 {
                // reagir: o vídeo comentado repete até o fim
                var at = bi.outStart
                while at < bi.outEnd - 0.05 {
                    let piece = min(bd, bi.outEnd - at)
                    try? brollTrack!.insertTimeRange(CMTimeRange(start: .zero, duration: CMTime(seconds: piece, preferredTimescale: ts)), of: bt, at: CMTime(seconds: at, preferredTimescale: ts))
                    at += piece
                }
                brollOrient[j] = orientation((try? await bt.load(.preferredTransform)) ?? .identity)
                brollLast = bi.outEnd
                continue
            }
            do {
                try brollTrack!.insertTimeRange(CMTimeRange(start: CMTime(seconds: bi.srcIn, preferredTimescale: ts), duration: CMTime(seconds: len, preferredTimescale: ts)), of: bt, at: CMTime(seconds: bi.outStart, preferredTimescale: ts))
                brollOrient[j] = orientation((try? await bt.load(.preferredTransform)) ?? .identity)
                brollLast = bi.outStart + len
            } catch { continue }
        }
        for t in tracks where t.segments.isEmpty { comp.removeTrack(t) }
        if aT.segments.isEmpty { comp.removeTrack(aT) }
        let mainEnd = tracks.filter { !$0.segments.isEmpty }.map { $0.timeRange.end }.max() ?? total
        if let bt = brollTrack, bt.timeRange.end > mainEnd { bt.removeTimeRange(CMTimeRange(start: mainEnd, end: bt.timeRange.end)) }
        let compEnd = mainEnd
        let renderer = FrameRenderer(tl, orientation: orientation(transform), brollOrientation: brollOrient)
        var instructions: [IrixInstruction] = []
        func cm(_ s: Double) -> CMTime { CMTime(seconds: s, preferredTimescale: ts) }
        // trechos principais (corte seco ou dissolve)
        struct Piece { var a: Double; var b: Double; var last: Bool; var layers: [(clip: Int, track: CMPersistentTrackID)]; var from: Int?; var dStart: Double; var dDur: Double }
        var pieces: [Piece] = []
        var cursor = 0.0
        for (k, c) in tl.clips.enumerated() {
            let id = tracks[trackOf[k]].trackID
            let start = starts[k]
            let end = start + c.duration
            let nextDis = k + 1 < tl.clips.count && tl.clips[k + 1].transitionIn == "dissolve"
            let soloEnd = nextDis ? starts[k + 1] : end
            if c.transitionIn == "dissolve" && k > 0 {
                let dEnd = start + c.transitionDur
                pieces.append(Piece(a: cursor, b: dEnd, last: false, layers: [(k - 1, tracks[trackOf[k - 1]].trackID), (k, id)], from: k - 1, dStart: start, dDur: c.transitionDur))
                cursor = dEnd
            }
            let isLast = k == tl.clips.count - 1
            let segEnd = isLast ? compEnd.seconds : soloEnd
            if segEnd > cursor + 1e-4 {
                pieces.append(Piece(a: cursor, b: segEnd, last: isLast, layers: [(k, id)], from: nil, dStart: 0, dDur: 0))
                cursor = segEnd
            }
        }
        // divide nos limites do B-roll
        let cuts = tl.broll.flatMap { [$0.outStart, $0.outEnd] }.sorted()
        for pc in pieces {
            var bounds = [pc.a] + cuts.filter { $0 > pc.a + 1e-3 && $0 < pc.b - 1e-3 } + [pc.b]
            bounds = bounds.reduce(into: [Double]()) { acc, v in if acc.isEmpty || v > acc.last! + 1e-4 { acc.append(v) } }
            for i in 0..<(bounds.count - 1) {
                let a = bounds[i], b = bounds[i + 1]
                let mid = (a + b) / 2
                let bj = tl.broll.firstIndex { $0.outStart <= mid && mid < $0.outEnd }
                var layers = pc.layers
                var bTrack: CMPersistentTrackID? = nil
                if let j = bj, tl.broll[j].kind == "video", brollOrient[j] != nil, let bt = brollTrack { bTrack = bt.trackID; layers.append((-1 - j, bt.trackID)) }
                let endT = (pc.last && i == bounds.count - 2) ? compEnd : cm(b)
                instructions.append(IrixInstruction(range: CMTimeRange(start: cm(a), end: endT), layers: layers, dissolveFrom: pc.from, dissolveStart: pc.dStart,
                                                    dissolveDur: pc.dDur, renderer: renderer, broll: bj, brollTrack: bTrack))
            }
        }
        let vc = AVMutableVideoComposition()
        vc.customVideoCompositorClass = IrixCompositor.self
        vc.renderSize = CGSize(width: tl.width, height: tl.height)
        vc.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(60, max(24, tl.fps.rounded()))))
        vc.instructions = instructions
        let checker = CompositionChecker()
        let ok = try await vc.isValid(for: comp, timeRange: CMTimeRange(start: .zero, duration: compEnd), validationDelegate: checker)
        if !ok {
            let desc = instructions.map { String(format: "[%.3f-%.3f %@]", $0.timeRange.start.seconds, $0.timeRange.end.seconds, $0.layers.map { "\($0.clip)@\($0.track)" }.joined(separator: ",")) }.joined()
            throw IrixError.export("composição inválida: \(checker.problems.joined(separator: "; ")) \(desc)")
        }

        return (comp, vc, tl, compEnd)
    }
}
