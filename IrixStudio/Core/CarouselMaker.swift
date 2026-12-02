import Foundation
import UIKit
import AVFoundation

/// Carrossel do Instagram a partir do vídeo: capa com o gancho, um slide por ponto principal e o fechamento.
enum CarouselMaker {
    struct Slide { var time: Double; var text: String; var kind: String }   // kind: capa | ponto | final

    /// escolhe os momentos: gancho, as frases mais fortes (em ordem) e a chamada final
    static func plan(_ tr: Transcript, _ an: Analysis, _ tl: Timeline, count: Int, title: String, cta: String) -> [Slide] {
        let kept = an.sentences.filter { tl.mapTime(($0.start + $0.end) / 2) != nil }.sorted { $0.start < $1.start }
        guard !kept.isEmpty else { return [] }
        var slides = [Slide(time: tl.mapTime(kept[0].start + 0.3) ?? 0.5, text: title.isEmpty ? HookTitle.headline(kept[0].text) : title, kind: "capa")]
        let body = kept.dropFirst().filter { TextUtil.contentTokens($0.text).count >= 3 }
        let best = body.sorted { $0.score > $1.score }.prefix(max(1, count - 2)).sorted { $0.start < $1.start }
        for s in best { slides.append(Slide(time: tl.mapTime((s.start + s.end) / 2) ?? 0, text: HookTitle.headline(s.text, maxWords: 14), kind: "ponto")) }
        slides.append(Slide(time: tl.mapTime((kept.last!.start + kept.last!.end) / 2) ?? max(0, tl.duration - 1), text: cta, kind: "final"))
        return slides
    }

    /// desenha os slides (1080×1350) com o quadro do vídeo e o texto
    static func render(_ slides: [Slide], video: URL, accent: UIColor) async -> [UIImage] {
        let gen = AVAssetImageGenerator(asset: AVURLAsset(url: video))
        gen.appliesPreferredTrackTransform = true
        gen.requestedTimeToleranceBefore = .zero; gen.requestedTimeToleranceAfter = .zero
        gen.maximumSize = CGSize(width: 1080, height: 1920)
        let size = CGSize(width: 1080, height: 1350)
        var out: [UIImage] = []
        for (k, sl) in slides.enumerated() {
            guard let (cg, _) = try? await gen.image(at: CMTime(seconds: max(0, sl.time), preferredTimescale: 600)) else { continue }
            let frame = UIImage(cgImage: cg)
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
            let img = UIGraphicsImageRenderer(size: size, format: fmt).image { ctx in
                // quadro preenchendo, com escurecimento embaixo
                let s = max(size.width / frame.size.width, size.height / frame.size.height)
                let w = frame.size.width * s, h = frame.size.height * s
                frame.draw(in: CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2 - h * 0.05, width: w, height: h))
                let g = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: [UIColor.black.withAlphaComponent(0).cgColor, UIColor.black.withAlphaComponent(0.85).cgColor] as CFArray, locations: [0, 1])!
                ctx.cgContext.drawLinearGradient(g, start: CGPoint(x: 0, y: size.height * 0.38), end: CGPoint(x: 0, y: size.height), options: [])
                let big = sl.kind == "capa"
                let font = UIFont(name: "Anton-Regular", size: big ? 104 : 74) ?? .systemFont(ofSize: big ? 96 : 68, weight: .black)
                let para = NSMutableParagraphStyle(); para.alignment = .left; para.lineSpacing = 4
                let txt = (big ? sl.text.uppercased() : sl.text) as NSString
                let attrs: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: UIColor.white, .paragraphStyle: para]
                let box = CGRect(x: 72, y: 0, width: size.width - 144, height: size.height)
                let r = txt.boundingRect(with: box.size, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
                let y = size.height - r.height - 130
                accent.setFill(); UIBezierPath(roundedRect: CGRect(x: 72, y: y - 34, width: 120, height: 14), cornerRadius: 7).fill()
                txt.draw(with: CGRect(x: 72, y: y, width: box.width, height: r.height + 10), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs, context: nil)
                // número do slide e "arrasta"
                let small: [NSAttributedString.Key: Any] = [.font: UIFont.systemFont(ofSize: 34, weight: .bold), .foregroundColor: UIColor.white.withAlphaComponent(0.85)]
                ("\(k + 1)/\(slides.count)" as NSString).draw(at: CGPoint(x: 72, y: 64), withAttributes: small)
                if k < slides.count - 1 { ("arrasta →" as NSString).draw(at: CGPoint(x: size.width - 250, y: size.height - 84), withAttributes: small) }
            }
            out.append(img)
        }
        return out
    }
}

/// biblioteca de ganchos (frases de abertura) por tema
enum HookLibrary {
    static let themes: [(String, [String])] = [
        ("Gestão e liderança", [
            "Ninguém te conta isso sobre liderar uma equipe:", "O erro que todo gestor de saúde comete no primeiro ano:", "Se a sua equipe vive apagando incêndio, assiste até o fim.",
            "3 sinais de que o seu time está desmotivado (e você não percebeu):", "Pare de cobrar resultado antes de fazer isso.", "Indicador bonito no papel não salva paciente. Olha isso:",
            "A reunião que mais muda um hospital dura 10 minutos.", "Como eu reduzi retrabalho na equipe sem contratar ninguém:"]),
        ("Saúde e segurança do paciente", [
            "Esse detalhe evita um erro grave e quase ninguém faz:", "Você sabia que a maioria dos eventos adversos começa assim?", "O checklist que salva vidas e é ignorado todo dia:",
            "Higienizar as mãos parece simples. Não é. Olha o porquê:", "Se você trabalha em centro cirúrgico, salva esse vídeo."]),
        ("Estética", [
            "Pare de fazer isso com a sua pele agora:", "O ativo que ninguém te indica (e funciona):", "Antes de qualquer procedimento, você precisa saber disso:",
            "3 mitos sobre estética que eu ouço toda semana:", "O que eu faria se tivesse só 5 minutos para cuidar da pele:", "Esse é o erro mais comum depois de um procedimento:"]),
        ("Treino e rotina", [
            "Eu mudei uma coisa no treino e o resultado apareceu:", "Se você treina e não vê resultado, é isso aqui:", "O que eu como num dia de dieta para secar:",
            "3 hábitos que fizeram diferença no meu shape:", "Ninguém fala desse erro na academia:", "Minha rotina real, sem filtro:"]),
        ("Curiosidade e polêmica", [
            "Isso vai contra tudo que te ensinaram:", "Talvez você não goste do que eu vou falar:", "A pergunta que mais me fazem é essa:",
            "Você está fazendo isso errado (e não é culpa sua):", "Se eu pudesse voltar no tempo, faria isso diferente:", "Espera até o final, porque a parte 3 muda tudo."]),
    ]
}
