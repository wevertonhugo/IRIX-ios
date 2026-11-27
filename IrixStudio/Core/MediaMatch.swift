import Foundation
import AVFoundation
import Vision
import UIKit

/// Porte de nexora/media_match.py: várias fotos/vídeos de uma vez. Cada mídia é entendida (nome, texto na imagem
/// pelo OCR, fala do vídeo) e vai para a frase que mais combina; o resto ocupa espaços livres, até 45% do vídeo.
struct MediaInfo: Codable {
    var path: String
    var kind: String
    var name: String
    var duration: Double = 0
    var ocr = ""
    var speech = ""
    var tokens: [String] = []
    var concept: String? = nil
}

enum MediaMatch {
    static let genericNames: Set<String> = ["img", "image", "imagem", "foto", "photo", "video", "vid", "whatsapp", "screenshot", "captura", "de",
                                            "tela", "dsc", "pxl", "mov", "mp4", "jpg", "jpeg", "png", "at", "copy", "copia", "final", "edit", "heic"]

    static func tokens(_ text: String) -> [String] {
        TextUtil.stripAccents(TextUtil.norm(text)).split(separator: " ").map(String.init).filter { $0.count >= 3 && !TextUtil.isDigits($0) && !TextUtil.stopwords.contains($0) && !genericNames.contains($0) }
    }

    static func ocr(_ cg: CGImage?) -> String {
        guard let cg else { return "" }
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.recognitionLanguages = ["pt-BR", "en-US"]
        try? VNImageRequestHandler(cgImage: cg, options: [:]).perform([req])
        return (req.results ?? []).compactMap { $0.topCandidates(1).first }.filter { $0.confidence >= 0.6 }.map(\.string).joined(separator: " ")
    }

    static func describe(_ path: String) async -> MediaInfo {
        let kind = Broll.mediaKind(path)
        var d = MediaInfo(path: path, kind: kind, name: ((path as NSString).lastPathComponent as NSString).deletingPathExtension)
        if kind == "image" {
            if let img = UIImage(contentsOfFile: path) {
                let sc = min(1, 1280 / max(img.size.width, img.size.height))
                let size = CGSize(width: img.size.width * sc, height: img.size.height * sc)
                let small = UIGraphicsImageRenderer(size: size).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
                d.ocr = ocr(small.cgImage)
            }
        } else {
            let asset = AVURLAsset(url: URL(fileURLWithPath: path))
            d.duration = (try? await asset.load(.duration).seconds) ?? 0
            let gen = AVAssetImageGenerator(asset: asset)
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 720, height: 720)
            if let (cg, _) = try? await gen.image(at: CMTime(seconds: min(d.duration / 2, 2), preferredTimescale: 600)) { d.ocr = ocr(cg) }
            if let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty, let audio = try? await AudioAnalysis.load(from: URL(fileURLWithPath: path), maxSeconds: 30),
               let words = try? await Transcriber.transcribe(audio, progress: { _ in }) {
                d.speech = String(words.map(\.text).joined(separator: " ").prefix(400))
            }
        }
        let text = [d.name.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " "), d.ocr, d.speech].joined(separator: " ")
        d.tokens = Array(Set(tokens(text))).sorted()
        d.concept = BrollConcepts.conceptFor(text)?.name
        return d
    }

    static func affinity(_ m: MediaInfo, _ sentence: String) -> (Double, String) {
        let stoks = Set(TextUtil.contentTokens(sentence).map { TextUtil.stripAccents($0) })
        let hits = m.tokens.filter { t in stoks.contains { $0.count >= 4 && $0.prefix(5) == t.prefix(5) } }
        var sc = 0.5 * Double(hits.count)
        var why: [String] = []
        if !hits.isEmpty { why.append("palavras em comum: " + hits.prefix(4).joined(separator: ", ")) }
        if let c = m.concept, BrollConcepts.conceptFor(sentence)?.name == c { sc += 1; why.append("mesmo tema (\(c))") }
        return (sc, why.joined(separator: "; "))
    }

    static func plan(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline, medias: [MediaInfo], log: inout [String]) -> [BrollItem] {
        guard !medias.isEmpty else { return [] }
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let sp = Broll.spans(tr, an, tl, skipTeaser: true)
        var protected = Set(plan.structure["conclusao"] ?? [])
        if let h = plan.hookId { protected.insert(h) }
        if let t = plan.teaserSid { protected.insert(t) }
        let teaserEnd = tl.clips.first?.label == "teaser" ? tl.clips[0].duration : 0
        let slots = plan.order.filter { sid in guard let s = sp[sid] else { return false }; return !protected.contains(sid) && s.0 >= max(3, teaserEnd + 0.5) && s.1 - s.0 >= 1.6 }
        var pairs: [(Double, Int, Int, String)] = []
        for (mi, m) in medias.enumerated() { for sid in slots { let (sc, why) = affinity(m, S[sid]!.text); if sc > 0 { pairs.append((sc, mi, sid, why)) } } }
        pairs.sort { $0.0 > $1.0 }
        var usedM = Set<Int>(), usedS = Set<Int>(), chosen: [(Int, Int, String)] = []
        for (_, mi, sid, why) in pairs where !usedM.contains(mi) && !usedS.contains(sid) {
            usedM.insert(mi); usedS.insert(sid)
            chosen.append((mi, sid, "combina com \"\(S[sid]!.text.prefix(50))\" (\(why))"))
        }
        var out: [BrollItem] = []
        var covered = 0.0
        func tryPlace(_ mi: Int, _ sid: Int, _ why: String) -> Bool {
            let m = medias[mi]
            let (a, b) = sp[sid]!
            let start = a + 0.2
            var dur = min(m.kind == "image" ? 3.2 : 3.8, max(1.6, b - start + 0.2))
            if m.kind == "video" && m.duration > 0 { dur = min(dur, max(1, m.duration - 0.6)) }
            var fit: Double? = nil
            for d0 in [dur, 2.4, 1.8, 1.4] {
                let d = min(dur, d0)
                if !out.contains(where: { start < $0.outEnd + 0.8 && $0.outStart < start + d + 0.8 }) { fit = d; break }
            }
            guard let d = fit, covered + d <= 0.45 * tl.duration else { return false }
            out.append(BrollItem(file: m.kind == "image" ? Broll.prepareImage(m.path) : m.path, srcIn: m.duration > d + 1.5 ? 0.5 : 0, kind: m.kind,
                                 outStart: (start * 1000).rounded() / 1000, outEnd: ((start + d) * 1000).rounded() / 1000, query: m.name, sentenceId: sid,
                                 provider: "suas mídias", credit: "arquivo próprio", page: m.path, manual: true, reason: why))
            covered += d
            return true
        }
        var placed = Set<Int>()
        for (mi, sid, why) in chosen {
            if tryPlace(mi, sid, why) { placed.insert(mi); usedS.insert(sid) } else { usedM.remove(mi) }
        }
        var free = slots.filter { !usedS.contains($0) }
        free.sort { a, b in
            let la = S[a]!.has("list_item") ? 0 : 1, lb = S[b]!.has("list_item") ? 0 : 1
            if la != lb { return la < lb }
            let da = sp[a]!.1 - sp[a]!.0, db = sp[b]!.1 - sp[b]!.0
            if da != db { return da > db }
            return sp[a]!.0 < sp[b]!.0
        }
        for mi in medias.indices where !placed.contains(mi) {
            var ok = false
            for sid in free {
                if tryPlace(mi, sid, usedM.contains(mi) ? "melhor espaço disponível próximo do tema" : "sem relação clara com a fala; colocada num espaço livre para variar a imagem") {
                    free.removeAll { $0 == sid }; ok = true; break
                }
            }
            if !ok { log.append("Mídia \"\(medias[mi].name)\" ficou de fora (sem espaço livre ou limite de 45% do vídeo)") }
        }
        return out.sorted { $0.outStart < $1.outStart }
    }
}

/// Porte de nexora/logo.py: fundo transparente e posição segura (fora do rosto, da legenda e dos botões das redes).
enum Logo {
    static let posNames = ["tl": "superior esquerdo", "tc": "superior centro", "tr": "superior direito", "ml": "meio esquerdo", "bl": "inferior esquerdo", "br": "inferior direito"]
    static let size: [Aspect: Double] = [.vertical: 0.16, .horizontal: 0.09, .portrait: 0.13, .square: 0.13]

    /// PNG com transparência; sem canal alfa e com fundo liso nos 4 cantos, remove o fundo ligado às bordas.
    static func prepare(_ path: String) throws -> (file: String, w: Int, h: Int, removed: Bool) {
        guard let ui = UIImage(contentsOfFile: path), let cg0 = ui.cgImage else { throw IrixError.export("Não consegui abrir a imagem da logo (use PNG ou JPG).") }
        let w = cg0.width, h = cg0.height
        var px = [UInt8](repeating: 0, count: w * h * 4)
        let cs = CGColorSpaceCreateDeviceRGB()
        px.withUnsafeMutableBytes { b in
            let ctx = CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            ctx.draw(cg0, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        let hasAlpha = { () -> Bool in for i in stride(from: 3, to: px.count, by: 4 * 7) where px[i] < 250 { return true }; return false }()
        var removed = false
        if !hasAlpha {
            let corners = [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)].map { (x, y) -> [Int] in let o = (y * w + x) * 4; return [Int(px[o]), Int(px[o + 1]), Int(px[o + 2])] }
            let spread = (0..<3).map { c in corners.map { $0[c] }.max()! - corners.map { $0[c] }.min()! }.max()!
            if spread < 25 {
                var mask = [Bool](repeating: false, count: w * h)
                for (sx, sy) in [(0, 0), (w - 1, 0), (0, h - 1), (w - 1, h - 1)] {
                    let o0 = (sy * w + sx) * 4
                    let ref = [Int(px[o0]), Int(px[o0 + 1]), Int(px[o0 + 2])]
                    var stack = [(sx, sy)]
                    while let (x, y) = stack.popLast() {
                        let i = y * w + x
                        if mask[i] { continue }
                        let o = i * 4
                        if abs(Int(px[o]) - ref[0]) > 14 || abs(Int(px[o + 1]) - ref[1]) > 14 || abs(Int(px[o + 2]) - ref[2]) > 14 { continue }
                        mask[i] = true
                        if x > 0 { stack.append((x - 1, y)) }; if x < w - 1 { stack.append((x + 1, y)) }
                        if y > 0 { stack.append((x, y - 1)) }; if y < h - 1 { stack.append((x, y + 1)) }
                    }
                }
                for i in 0..<(w * h) where mask[i] { let o = i * 4; px[o] = 0; px[o + 1] = 0; px[o + 2] = 0; px[o + 3] = 0 }
                removed = true
            }
        }
        // recorta a área útil
        var x0 = w, y0 = h, x1 = -1, y1 = -1
        for y in 0..<h { for x in 0..<w where px[(y * w + x) * 4 + 3] > 10 { x0 = min(x0, x); x1 = max(x1, x); y0 = min(y0, y); y1 = max(y1, y) } }
        if x1 < x0 { x0 = 0; y0 = 0; x1 = w - 1; y1 = h - 1 }
        let full = px.withUnsafeMutableBytes { b in
            CGContext(data: b.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: cs, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!.makeImage()!
        }
        let cropped = full.cropping(to: CGRect(x: x0, y: y0, width: x1 - x0 + 1, height: y1 - y0 + 1)) ?? full
        let dst = IrixSettings.mediaDir.appendingPathComponent("logo_\(BrollNet.sha(path + "\(Date().timeIntervalSince1970)").prefix(12)).png")
        try UIImage(cgImage: cropped).pngData()?.write(to: dst)
        return (dst.path, cropped.width, cropped.height, removed)
    }

    static func rect(_ pos: String, _ w: Double, _ h: Double, _ aspect: Aspect) -> (Double, Double, Double, Double) {
        let m = aspect != .vertical ? 0.045 : 0.05
        let top = aspect == .vertical ? 0.10 : m
        let bottom = (aspect == .vertical ? 0.78 : (aspect == .horizontal ? 0.85 : 1.0)) - m
        var x = ["tl": m, "ml": m, "bl": m, "tc": 0.5 - w / 2, "tr": 1 - m - w, "br": 1 - m - w][pos] ?? m
        if aspect == .vertical && pos == "br" { x = 0.82 - m - w }
        let y = ["tl": top, "tc": top, "tr": top, "ml": 0.42 - h / 2, "bl": bottom - h, "br": bottom - h][pos] ?? top
        return (x, y, x + w, y + h)
    }

    static func place(_ tl: Timeline, aspect: Aspect, logo: (file: String, w: Int, h: Int, removed: Bool), vision: VisionData?, pos: String, scale: Double, opacity: Double) -> LogoPlacement {
        let outAr = Double(tl.width) / Double(tl.height)
        var w = (size[aspect] ?? 0.13) * max(0.4, min(2, scale))
        var h = w * outAr * Double(logo.h) / Double(max(1, logo.w))
        if h > 0.12 { w *= 0.12 / h; h = 0.12 }
        var cands: [String]
        var free: (Double, Double)? = nil
        if pos.hasPrefix("xy:") {
            let v = pos.dropFirst(3).split(separator: ",").compactMap { Double($0) }
            free = v.count == 2 ? (max(0, min(1 - w, v[0])), max(0, min(1 - h, v[1]))) : (0.04, 0.1)
            cands = [pos]
        } else {
            cands = posNames[pos] != nil ? [pos] : (aspect != .vertical ? ["tl", "tr", "tc", "bl", "br", "ml"] : ["tl", "tr", "tc", "ml", "bl"])
        }
        var faces: [(Double, Double, Double, Double)] = []
        if let vision {
            for c in tl.clips { let z = max(c.zoomStart, c.zoomEnd); for f in vision.window(c.srcIn, c.srcOut) { if let face = f.face { faces.append(TimelineBuilder.faceRectOut(tl, c, face, z: z)) } } }
        }
        var cap: (Double, Double, Double, Double)? = nil
        if !tl.captions.isEmpty { let cy = tl.captionPos.y ?? 0.70; cap = (0.05, cy - 0.07, 0.95, cy + 0.07) }
        var best: (Double, String, (Double, Double, Double, Double), Double, Double, Double)? = nil
        for (i, p) in cands.enumerated() {
            let r = free.map { ($0.0, $0.1, $0.0 + w, $0.1 + h) } ?? rect(p, w, h, aspect)
            let ui = (HookTitle.uiZones[aspect] ?? []).map { HookTitle.overlap(r, $0) }.reduce(0, +) / (w * h)
            let face = faces.isEmpty ? 0 : Double(faces.filter { HookTitle.overlap(r, $0) > 0.02 * w * h }.count) / Double(faces.count)
            let capo = cap.map { HookTitle.overlap(r, $0) / (w * h) } ?? 0
            let score = 3 * ui + 2 * face + capo + 0.03 * Double(i)
            if best == nil || score < best!.0 { best = (score, p, r, face, ui, capo) }
        }
        let (_, p, r, face, ui, capo) = best!
        let reason = "\(posNames[p] ?? "posição escolhida por você"): cruza o rosto em \(Int((face * 100).rounded()))% dos quadros, fora dos botões das redes"
        return LogoPlacement(file: logo.file, x: r.0, y: r.1, w: w, opacity: opacity, pos: p, reason: reason, faceOverlap: face, uiOverlap: ui, captionOverlap: capo)
    }
}
