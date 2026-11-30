import Foundation
import UIKit
import AVFoundation

// MARK: roteiro sem IA (modelos prontos)

struct ScriptFormat: Identifiable { var id: String; var name: String; var hint: String }

enum ScriptBuilder {
    static let formats: [ScriptFormat] = [
        ScriptFormat(id: "dica", name: "Dica rápida", hint: "Uma dica prática e o porquê"),
        ScriptFormat(id: "lista", name: "Lista (3 passos)", hint: "Três itens em sequência"),
        ScriptFormat(id: "mito", name: "Mito ou verdade", hint: "Uma crença comum e a resposta"),
        ScriptFormat(id: "erro", name: "Erro comum", hint: "O erro que quase todo mundo comete"),
        ScriptFormat(id: "historia", name: "Antes e depois", hint: "Como era, o que mudou, o resultado"),
        ScriptFormat(id: "opiniao", name: "Opinião polêmica", hint: "Uma opinião forte e os motivos"),
    ]
    static let ctas = ["Salva esse vídeo pra não esquecer.", "Manda pra alguém que precisa ver isso.", "Comenta aqui o que você achou.", "Me segue pra mais conteúdo assim."]

    static func pick<T>(_ list: [T], _ seed: Int) -> T { list[((seed % list.count) + list.count) % list.count] }

    /// monta o roteiro com o tema e os pontos que você escreveu (um por linha); `seed` troca as frases de gancho
    static func make(format: String, topic: String, points: [String], audience: String, cta: Int, seed: Int) -> String {
        let t = topic.trimmingCharacters(in: .whitespaces).isEmpty ? "esse assunto" : topic.trimmingCharacters(in: .whitespaces)
        let pub = audience.trimmingCharacters(in: .whitespaces)
        let pts = points.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        func p(_ i: Int, _ fallback: String) -> String { i < pts.count ? pts[i] : fallback }
        let para = pub.isEmpty ? "" : " Se você é \(pub), presta atenção."
        var lines: [String] = []
        switch format {
        case "lista":
            lines.append(pick(["\(pts.isEmpty ? 3 : max(3, pts.count)) coisas sobre \(t) que ninguém te conta.", "Se eu pudesse te ensinar só 3 coisas sobre \(t), seriam essas.", "Para de errar em \(t). Faz isso aqui."], seed) + para)
            lines.append("Primeiro: \(p(0, "[primeiro ponto]")).")
            lines.append("Segundo: \(p(1, "[segundo ponto]")).")
            lines.append("E o terceiro, que quase ninguém faz: \(p(2, "[terceiro ponto]")).")
            for (k, x) in pts.dropFirst(3).enumerated() { lines.append("Bônus \(k + 1): \(x).") }
        case "mito":
            lines.append(pick(["Você ainda acredita que \(p(0, "[o mito]"))?", "Isso sobre \(t) é mito, e eu vou te provar.", "Todo mundo fala que \(p(0, "[o mito]")). Mas não é bem assim."], seed) + para)
            lines.append("Na verdade, \(p(1, "[o que é verdade]")).")
            lines.append("E o motivo é simples: \(p(2, "[a explicação]")).")
        case "erro":
            lines.append(pick(["O maior erro em \(t) é esse aqui.", "Se você faz isso em \(t), para agora.", "90% das pessoas erram nisso quando o assunto é \(t)."], seed) + para)
            lines.append("O erro é: \(p(0, "[o erro]")).")
            lines.append("Isso acontece porque \(p(1, "[a causa]")).")
            lines.append("O certo é: \(p(2, "[o que fazer]")).")
        case "historia":
            lines.append(pick(["Há um tempo eu \(p(0, "[como era antes]")).", "Eu não acreditava que \(t) ia mudar tanto a minha vida.", "Olha o que aconteceu quando eu mudei uma coisa em \(t)."], seed) + para)
            lines.append("Até que eu decidi \(p(1, "[o que mudou]")).")
            lines.append("Hoje, \(p(2, "[o resultado]")).")
            lines.append("E você também consegue.")
        case "opiniao":
            lines.append(pick(["Vou falar o que ninguém tem coragem sobre \(t).", "Talvez você não goste disso, mas precisa ouvir.", "Minha opinião sincera sobre \(t)."], seed) + para)
            lines.append("Eu acho que \(p(0, "[sua opinião]")).")
            lines.append("Primeiro porque \(p(1, "[motivo 1]")).")
            lines.append("E segundo porque \(p(2, "[motivo 2]")).")
        default:
            lines.append(pick(["Uma dica sobre \(t) que mudou tudo pra mim.", "Faz isso hoje se você quer melhorar em \(t).", "Ninguém te conta isso sobre \(t)."], seed) + para)
            lines.append("A dica é: \(p(0, "[a dica]")).")
            lines.append("Funciona porque \(p(1, "[o motivo]")).")
            if pts.count > 2 { lines.append("E um extra: \(pts[2]).") }
        }
        lines.append(ctas[max(0, min(ctas.count - 1, cta))])
        return lines.joined(separator: "\n\n")
    }

    // roteiros guardados
    struct Saved: Codable, Identifiable { var id: String; var title: String; var text: String; var date: Date }
    static var url: URL { IrixSettings.dataDir.appendingPathComponent("roteiros.json") }
    static func all() -> [Saved] { (try? JSONDecoder().decode([Saved].self, from: Data(contentsOf: url))) ?? [] }
    static func save(_ s: Saved) {
        var l = all().filter { $0.id != s.id }; l.insert(s, at: 0)
        if let d = try? JSONEncoder().encode(Array(l.prefix(50))) { try? d.write(to: url) }
    }
    static func delete(_ id: String) { if let d = try? JSONEncoder().encode(all().filter { $0.id != id }) { try? d.write(to: url) } }
}

// MARK: juntar vários vídeos

enum VideoMerge {
    /// junta na ordem, em pé (1080x1920), cada vídeo centralizado sem cortar
    static func merge(_ urls: [URL], to out: URL, progress: @escaping (Double) -> Void) async throws {
        let comp = AVMutableComposition()
        guard let vT = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let aT = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else { throw IrixError.export("não consegui juntar") }
        let render = CGSize(width: 1080, height: 1920)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: vT)
        var cursor = CMTime.zero
        for u in urls {
            let a = AVURLAsset(url: u)
            guard let v = try await a.loadTracks(withMediaType: .video).first else { continue }
            let dur = try await a.load(.duration)
            let range = CMTimeRange(start: .zero, duration: dur)
            try vT.insertTimeRange(range, of: v, at: cursor)
            if let au = try await a.loadTracks(withMediaType: .audio).first { try? aT.insertTimeRange(range, of: au, at: cursor) }
            let t = try await v.load(.preferredTransform)
            let nat = try await v.load(.naturalSize)
            let r = CGRect(origin: .zero, size: nat).applying(t)
            let sz = CGSize(width: abs(r.width), height: abs(r.height))
            let s = min(render.width / sz.width, render.height / sz.height)
            var m = t.concatenating(CGAffineTransform(translationX: -r.minX, y: -r.minY))
            m = m.concatenating(CGAffineTransform(scaleX: s, y: s))
            m = m.concatenating(CGAffineTransform(translationX: (render.width - sz.width * s) / 2, y: (render.height - sz.height * s) / 2))
            layer.setTransform(m, at: cursor)
            cursor = cursor + dur
        }
        guard cursor > .zero else { throw IrixError.export("nenhum vídeo válido") }
        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, duration: cursor)
        ins.layerInstructions = [layer]
        let vc = AVMutableVideoComposition()
        vc.renderSize = render
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = [ins]
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { throw IrixError.export("não consegui exportar") }
        ex.videoComposition = vc
        ex.outputURL = out
        ex.outputFileType = .mov
        try? FileManager.default.removeItem(at: out)
        let timer = Task { while !Task.isCancelled { progress(Double(ex.progress)); try? await Task.sleep(nanoseconds: 300_000_000) } }
        await ex.export()
        timer.cancel()
        guard ex.status == .completed else { throw IrixError.export("falha ao juntar: \(ex.error?.localizedDescription ?? "erro")") }
    }
}

// MARK: capa do Reels

enum CoverMaker {
    /// melhores momentos para a capa: rosto presente, nítido e bem iluminado, espaçados
    static func bestTimes(_ vision: VisionData?, duration: Double, count: Int = 4) -> [Double] {
        guard let v = vision, !v.frames.isEmpty else { return (0..<count).map { duration * (0.15 + 0.7 * Double($0) / Double(max(1, count - 1))) } }
        let ref = max(1e-6, VisionData.median(v.frames.map(\.sharp)))
        let scored = v.frames.filter { $0.face != nil }.map { f -> (Double, Double) in
            let face = f.face!
            let size = min(1, face[2] * 3)
            let center = 1 - min(1, abs(face[0] - 0.5) * 2)
            let expo = 1 - min(1, abs(f.luma - 125) / 125)
            return (f.t, 0.4 * min(1.5, f.sharp / ref) + 0.25 * size + 0.2 * center + 0.15 * expo)
        }.sorted { $0.1 > $1.1 }
        var out: [Double] = []
        for (t, _) in scored where !out.contains(where: { abs($0 - t) < max(1.5, duration / 10) }) { out.append(t); if out.count >= count { break } }
        return out.isEmpty ? [duration * 0.2] : out.sorted()
    }

    /// quadro do original, recortado no formato e com o título
    static func make(source: URL, at t: Double, focusX: Double, size: CGSize, title: String, style: String, bg: String, fg: String) async -> UIImage? {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: source))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        guard let (cg, _) = try? await gen.image(at: CMTime(seconds: t, preferredTimescale: 600)) else { return nil }
        let frame = UIImage(cgImage: cg)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        return UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
            let s = max(size.width / frame.size.width, size.height / frame.size.height)
            let dw = frame.size.width * s, dh = frame.size.height * s
            let x = max(size.width - dw, min(0, size.width / 2 - CGFloat(focusX) * dw))
            frame.draw(in: CGRect(x: x, y: (size.height - dh) / 2, width: dw, height: dh))
            let cgc = ctx.cgContext
            let shade = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.black.withAlphaComponent(0.55).cgColor, UIColor.clear.cgColor] as CFArray, locations: [0, 1])!
            cgc.drawLinearGradient(shade, start: .zero, end: CGPoint(x: 0, y: size.height * 0.45), options: [])
            guard !title.isEmpty else { return }
            var look = CaptionRenderer.titleLooks[style] ?? CaptionRenderer.titleLooks["amarelo"]!
            if let b = CaptionRenderer.color(hex: bg) { look.1 = b; look.2 = true }
            if let f = CaptionRenderer.color(hex: fg) { look.0 = f }
            let para = NSMutableParagraphStyle(); para.alignment = .center
            var fs = size.width * 0.105
            let maxW = size.width * 0.86
            var attr: [NSAttributedString.Key: Any] = [:]
            var rect = CGRect.zero
            repeat {
                attr = [.font: CaptionRenderer.uiFont("Anton", size: fs), .foregroundColor: look.0, .paragraphStyle: para]
                rect = (title as NSString).boundingRect(with: CGSize(width: maxW, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: attr, context: nil)
                fs *= 0.93
            } while rect.height > size.height * 0.3 && fs > 20
            let tr = CGRect(x: (size.width - maxW) / 2, y: size.height * 0.11, width: maxW, height: ceil(rect.height))
            if look.2, let box = look.1 {
                box.setFill()
                UIBezierPath(roundedRect: tr.insetBy(dx: -size.width * 0.03, dy: -size.width * 0.02), cornerRadius: size.width * 0.02).fill()
            } else {
                attr[.strokeColor] = UIColor.black; attr[.strokeWidth] = -4.0
            }
            (title as NSString).draw(with: tr, options: [.usesLineFragmentOrigin], attributes: attr, context: nil)
        }
    }
}
