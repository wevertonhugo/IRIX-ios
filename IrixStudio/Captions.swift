import UIKit
import AVFoundation

/// Legendas karaokê: blocos de até 3 palavras; as palavras já faladas ficam na cor de destaque.
enum Captions {
    struct Chunk { var words: [Word] }

    static func chunks(_ words: [Word]) -> [Chunk] {
        var out: [Chunk] = []
        var cur: [Word] = []
        for w in words {
            if let last = cur.last, cur.count >= 3 || w.start - last.end > 0.45 || (last.text.last.map { ".?!,".contains($0) } ?? false) {
                out.append(Chunk(words: cur)); cur = []
            }
            cur.append(w)
        }
        if !cur.isEmpty { out.append(Chunk(words: cur)) }
        return out
    }

    static func image(words: [String], spoken: Int, width: CGFloat, highlight: UIColor) -> CGImage? {
        let fontSize = width * 0.075
        let font = UIFont.systemFont(ofSize: fontSize, weight: .black)
        let para = NSMutableParagraphStyle()
        para.alignment = .center
        para.lineBreakMode = .byWordWrapping
        let text = NSMutableAttributedString()
        for (i, w) in words.enumerated() {
            let color: UIColor = i < spoken ? highlight : .white
            let piece = (i == 0 ? "" : " ") + w.uppercased()
            text.append(NSAttributedString(string: piece, attributes: [
                .font: font, .foregroundColor: color, .paragraphStyle: para,
                .strokeColor: UIColor.black, .strokeWidth: -7.0
            ]))
        }
        let maxW = width * 0.86
        let bounds = text.boundingRect(with: CGSize(width: maxW, height: .greatestFiniteMagnitude),
                                       options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        let size = CGSize(width: maxW, height: ceil(bounds.height) + fontSize * 0.4)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        let img = UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.setShadow(offset: CGSize(width: 0, height: fontSize * 0.06), blur: fontSize * 0.15,
                                    color: UIColor.black.withAlphaComponent(0.6).cgColor)
            text.draw(with: CGRect(x: 0, y: fontSize * 0.2, width: maxW, height: size.height),
                      options: [.usesLineFragmentOrigin, .usesFontLeading], context: nil)
        }
        return img.cgImage
    }

    /// Adiciona as camadas de legenda (tempos já no vídeo final) sobre o vídeo.
    static func addLayers(to parent: CALayer, words: [Word], size: CGSize, highlight: UIColor) {
        let list = chunks(words)
        for (ci, chunk) in list.enumerated() {
            let texts = chunk.words.map { $0.text.trimmingCharacters(in: CharacterSet(charactersIn: ".,!?;:")) }
            let chunkEnd = ci + 1 < list.count ? min(list[ci + 1].words[0].start, chunk.words.last!.end + 0.6) : chunk.words.last!.end + 0.6
            for k in chunk.words.indices {
                let start = chunk.words[k].start
                let end = k + 1 < chunk.words.count ? chunk.words[k + 1].start : chunkEnd
                guard end > start, let cg = image(words: texts, spoken: k + 1, width: size.width, highlight: highlight) else { continue }
                let layer = CALayer()
                let w = CGFloat(cg.width), h = CGFloat(cg.height)
                // origem embaixo à esquerda: legenda a ~22% da altura, abaixo do rosto
                layer.frame = CGRect(x: (size.width - w) / 2, y: size.height * 0.22, width: w, height: h)
                layer.contents = cg
                layer.contentsGravity = .resizeAspect
                layer.opacity = 0
                let anim = CABasicAnimation(keyPath: "opacity")
                anim.fromValue = 1
                anim.toValue = 1
                anim.beginTime = start <= 0 ? AVCoreAnimationBeginTimeAtZero : start
                anim.duration = end - start
                anim.isRemovedOnCompletion = false
                anim.fillMode = .removed
                layer.add(anim, forKey: "show")
                parent.addSublayer(layer)
            }
        }
    }
}
