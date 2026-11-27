import Foundation

/// Porte de nexora/hook_title.py: texto do gancho na tela.
enum HookTitle {
    static let leads = #"^(e|ent[aã]o|olha|ó|bom|gente|galera|pessoal|tipo|assim|n[eé]|a[ií]|cara|mano)[,.!]?\s+"#
    static let styles: [(String, String)] = [("amarelo", "Caixa amarela"), ("branco", "Caixa branca"), ("contorno", "Letras com contorno"), ("roxo", "Caixa roxa")]
    /// zonas dos botões das redes (x0, y0, x1, y1)
    static let uiZones: [Aspect: [(Double, Double, Double, Double)]] = [
        .vertical: [(0, 0, 1, 0.09), (0.82, 0.40, 1, 0.88), (0, 0.78, 1, 1)], .horizontal: [(0, 0.85, 1, 1)], .portrait: [], .square: []]

    static func overlap(_ a: (Double, Double, Double, Double), _ b: (Double, Double, Double, Double)) -> Double {
        max(0, min(a.2, b.2) - max(a.0, b.0)) * max(0, min(a.3, b.3) - max(a.1, b.1))
    }

    static func headline(_ text: String, maxWords: Int = 8) -> String {
        var t = text.split(separator: " ").joined(separator: " ")
        for _ in 0..<3 { t = t.replacingOccurrences(of: leads, with: "", options: [.regularExpression, .caseInsensitive]) }
        let q = t.trimmingCharacters(in: .whitespaces).hasSuffix("?")
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: " .!,;:…?"))
        var words = t.split(separator: " ").map(String.init)
        if words.count > maxWords {
            var cut = maxWords
            var k = maxWords
            while k > 3 { if words[k - 1].hasSuffix(",") { cut = k; break }; k -= 1 }
            words = Array(words.prefix(cut))
            let tail: Set<String> = ["e", "de", "do", "da", "dos", "das", "que", "a", "o", "as", "os", "em", "no", "na", "para", "pra", "com",
                                     "mas", "ou", "um", "uma", "por", "se", "minha", "meu", "sua", "seu"]
            while words.count > 3 && tail.contains(TextUtil.norm(words.last!.trimmingCharacters(in: CharacterSet(charactersIn: ",")))) { words.removeLast() }
            t = words.joined(separator: " ").trimmingCharacters(in: CharacterSet(charactersIn: ",")) + "…"
        }
        t = t.trimmingCharacters(in: CharacterSet(charactersIn: ","))
        return (t + (q && !t.hasSuffix("…") ? "?" : "")).uppercased()
    }

    static func hookRange(_ tl: Timeline, _ plan: EditPlan) -> (Double, Double) {
        let outs = tl.clipOutStarts()
        let teaser = zip(tl.clips, outs).filter { $0.0.label == "teaser" }.map { ($0.1, $0.1 + $0.0.duration) }
        if let f = teaser.first { return (f.0, teaser.map(\.1).max()!) }
        let seg = zip(tl.clips, outs).filter { $0.0.sentenceId == plan.hookId && plan.hookId != nil }.map { ($0.1, $0.1 + $0.0.duration) }
        if let f = seg.first { return (f.0, seg.map(\.1).max()!) }
        return (0, min(4, tl.duration))
    }

    static func place(_ tl: Timeline, _ plan: EditPlan, _ an: Analysis, vision: VisionData?) -> TitleOverlay? {
        let p = plan.params
        var src = p.hookTitleText.trimmingCharacters(in: .whitespaces)
        if src.isEmpty, let h = plan.hookId { src = an.sentences.first { $0.id == h }?.text ?? "" }
        let text = p.hookTitleText.isEmpty ? headline(src) : src.uppercased()
        guard !text.isEmpty else { return nil }
        let (a, b) = hookRange(tl, plan)
        let end: Double
        switch p.hookTitleDur {
        case "3s": end = min(tl.duration, a + 3)
        case "5s": end = min(tl.duration, a + 5)
        case "video": end = tl.duration
        default: end = min(tl.duration, max(b, a + 2.5))
        }
        let vertical = tl.height >= tl.width
        let nLines = max(1, Int(ceil(Double(text.count) / (vertical ? 18 : 30))))
        let h = 0.066 * Double(nLines) + 0.025
        var faces: [(Double, Double, Double, Double)] = []
        if let vision {
            for (c, o) in zip(tl.clips, tl.clipOutStarts()) {
                if o > end { break }
                let z = max(c.zoomStart, c.zoomEnd)
                for f in vision.window(c.srcIn, c.srcOut) { if let face = f.face { faces.append(TimelineBuilder.faceRectOut(tl, c, face, z: z)) } }
            }
        }
        var cap: (Double, Double, Double, Double)? = nil
        if !tl.captions.isEmpty {
            let cy = (tl.captionPos.y ?? 0.75) + tl.captionPos.offset
            cap = (0.05, cy - 0.08, 0.95, cy + 0.06)
        }
        let cands: [Double] = p.hookTitleY.map { [max(0.02, min(0.9, $0))] } ?? (vertical ? [0.11, 0.15, 0.20, 0.26, 0.55, 0.60] : [0.08, 0.12, 0.60])
        var best: (Double, Double)? = nil
        for (i, y) in cands.enumerated() {
            let r = (0.08, y, 0.92, y + h)
            let face = faces.isEmpty ? 0 : Double(faces.filter { overlap(r, $0) > 0.03 * 0.84 * h }.count) / Double(faces.count)
            let ui = (uiZones[p.aspect] ?? []).map { overlap(r, $0) }.reduce(0, +) / (0.84 * h)
            let co = cap.map { overlap(r, $0) / (0.84 * h) } ?? 0
            let score = 3 * face + 2 * ui + 2 * co + 0.04 * Double(i)
            if best == nil || score < best!.0 { best = (score, y) }
        }
        return TitleOverlay(text: text, start: ((a + 0.1) * 1000).rounded() / 1000, end: (end * 1000).rounded() / 1000, y: best!.1, h: h, style: p.hookTitleStyle)
    }
}

/// Porte de nexora/sfx.py (regras de onde entram os efeitos). A síntese dos sons fica em AudioEngine.
enum SFXPlanner {
    static let kinds: [String: String] = ["whoosh": "transição (sopro)", "swoosh": "entrada de imagem (sopro curto)", "pop": "pop (item / destaque)",
                                          "tick": "tique (número / lista)", "boom": "impacto grave (ênfase)", "riser": "subida (antes do final)",
                                          "ding": "sino suave (chamada final)"]
    static let density: [String: (Int, Double)] = ["A": (5, 2.5), "B": (14, 1.2), "C": (5, 2.0)]
    static let baseGain: [String: Double] = ["whoosh": -2, "swoosh": -4, "pop": -6, "tick": -8, "boom": -3, "riser": -6, "ding": -8]

    static func plan(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline) -> [SfxEvent] {
        let p = plan.params
        if p.sfx == "off" || (p.sfx == "auto" && p.sfxAmount <= -2) { return [] }
        let style = p.style
        var (perMin, spacing) = density[style] ?? (6, 2.0)
        perMin = max(1, Int(Double(perMin) * (1 + 0.5 * Double(max(-1, min(1, p.sfxAmount))))))
        if p.sfx == "on" && style != "B" { perMin = max(perMin, 8) }
        let sidOf = TimelineBuilder.wordSentenceMap(an)
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let starts = tl.clipOutStarts()
        var firstOut: [Int: Double] = [:]
        for (c, o) in zip(tl.clips, starts) {
            for (i, w) in tr.words.enumerated() where c.srcIn <= w.start && w.end <= c.srcOut + 1e-3 {
                if let sid = sidOf[i] {
                    let t = o + w.start - c.srcIn
                    if firstOut[sid] == nil || t < firstOut[sid]! { firstOut[sid] = t }
                }
            }
        }
        var cands: [(Int, Double, String, String)] = []
        if let first = tl.clips.first, first.label == "teaser" { cands.append((0, max(0.8, first.duration - 0.18), "whoosh", "virada do teaser para o vídeo")) }
        if let c0 = plan.structure["conclusao"]?.first, let tf = firstOut[c0], tf > 4 {
            cands.append((1, max(0.2, tf - 1.25), "riser", "subida antes da conclusão"))
            if style == "B" { cands.append((3, tf, "boom", "impacto na virada para a conclusão")) }
        }
        if let last = plan.order.last, let t = firstOut[last], style != "A" {
            let txt = S[last]!.text.lowercased()
            if ["comenta", "segue", "compartilha", "salva", "manda", "link"].contains(where: { txt.contains($0) }) {
                cands.append((2, t + 0.05, "ding", "chamada para ação no final"))
            }
        }
        for sid in plan.order where S[sid]!.has("list_item") {
            if let t = firstOut[sid] { cands.append((2, max(0, t - 0.04), style == "B" ? "pop" : "tick", "início de item da lista")) }
        }
        for (k, (c, o)) in zip(tl.clips, starts).enumerated() where k > 0 {
            if c.transitionIn == "dissolve" { cands.append((2, max(0, o - 0.2), "whoosh", "transição entre seções")) }
            else if style == "B" && c.zoomStart > 1.1 && c.label != "split" { cands.append((4, o, "swoosh", "corte com zoom")) }
        }
        let limit = max(1, Int(Double(perMin) * max(tl.duration, 1) / 60 + 0.5))
        var chosen: [SfxEvent] = []
        for (_, t, kind, why) in cands.sorted(by: { ($0.0, $0.1) < ($1.0, $1.1) }) {
            if t < 0.8 || t > tl.duration - 0.3 { continue }
            if p.sfxSkip.contains(where: { abs($0 - t) < 0.3 }) { continue }
            if chosen.contains(where: { abs(t - $0.t) < spacing }) { continue }
            if chosen.count >= limit { break }
            chosen.append(SfxEvent(t: (t * 1000).rounded() / 1000, kind: kind, gainDb: ((p.sfxLevelDb + baseGain[kind]!) * 10).rounded() / 10, reason: why))
        }
        return chosen.sorted { $0.t < $1.t }
    }
}
