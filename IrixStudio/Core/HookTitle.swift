import Foundation

/// Porte de nexora/hook_title.py: texto do gancho na tela.
enum HookTitle {
    static let leads = #"^(e|ent[aã]o|olha|ó|bom|gente|galera|pessoal|tipo|assim|n[eé]|a[ií]|cara|mano)[,.!]?\s+"#
    static let styles: [(String, String)] = [("amarelo", "Caixa amarela"), ("branco", "Caixa branca"), ("preto", "Caixa preta"), ("vermelho", "Caixa vermelha"),
                                             ("rosa", "Caixa rosa"), ("roxo", "Caixa roxa"), ("azul", "Caixa azul"), ("ciano", "Caixa ciano"), ("verde", "Caixa verde neon"),
                                             ("laranja", "Caixa laranja"), ("contorno", "Letras brancas com contorno"), ("contorno_amarelo", "Letras amarelas com contorno"),
                                             ("contorno_rosa", "Letras rosa com contorno"), ("contorno_verde", "Letras verdes com contorno")]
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
        if src.isEmpty, p.hookRange != nil, !p.hookRangeText.isEmpty, plan.teaserSid != nil { src = p.hookRangeText }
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
        var tt = TitleOverlay(text: text, start: ((a + 0.1) * 1000).rounded() / 1000, end: (end * 1000).rounded() / 1000, y: best!.1, h: h, style: p.hookTitleStyle)
        tt.bg = p.hookTitleBg; tt.fg = p.hookTitleFg
        return tt
    }
}

/// Porte de nexora/sfx.py (regras de onde entram os efeitos). A síntese dos sons fica em AudioEngine.
enum SFXPlanner {
    static let kinds: [String: String] = ["whoosh": "transição (sopro)", "swoosh": "entrada de imagem (sopro curto)", "pop": "pop (item / destaque)",
                                          "tick": "tique (número / lista)", "boom": "impacto grave (ênfase)", "riser": "subida (antes do final)",
                                          "ding": "sino suave (chamada final)", "vineboom": "boom de meme (ênfase forte)", "impact": "pancada (abertura / virada)",
                                          "camera": "obturador (foto)", "glitch": "glitch digital (corte rápido)", "typing": "teclado (texto na tela)",
                                          "notify": "notificação (pergunta / \"sabia que\")", "cash": "caixa registradora (dinheiro)",
                                          "scratch": "arranhão de disco (\"mas...\" / virada)", "bubble": "bolha (aparição leve)", "braam": "impacto de cinema (final)",
                                          "whoosh_soft": "whoosh suave (Editto)", "pop_ui": "pop de interface (Editto)", "impact_soft": "impacto suave (Editto)", "shimmer": "brilho (Editto)",
                                          "riser_sweep": "subida riser (Editto)", "digital_click": "clique digital (Editto)", "magic_sparkle": "brilho mágico (Editto)", "bass_drop": "bass drop (Editto)"]
    /// ordem de exibição para escolher à mão
    static let menu = ["whoosh", "swoosh", "pop", "bubble", "tick", "boom", "vineboom", "impact", "braam", "riser", "ding", "notify", "cash", "camera", "glitch", "typing", "scratch", "whoosh_soft", "pop_ui", "impact_soft", "shimmer", "riser_sweep", "digital_click", "magic_sparkle", "bass_drop"]
    static let density: [String: (Int, Double)] = ["A": (5, 2.5), "B": (14, 1.2), "C": (5, 2.0)]
    static let baseGain: [String: Double] = ["whoosh": -2, "swoosh": -4, "pop": -6, "tick": -8, "boom": -3, "riser": -6, "ding": -8,
                                             "vineboom": -3, "impact": -3, "camera": -6, "glitch": -9, "typing": -9, "notify": -7, "cash": -6, "scratch": -6, "bubble": -6, "braam": -4,
                                             "whoosh_soft": -3, "pop_ui": -5, "impact_soft": -3, "shimmer": -6, "riser_sweep": -5, "digital_click": -7, "magic_sparkle": -6, "bass_drop": -4]

    static let moneyWords = ["dinheiro", "reais", "real", "grana", "lucro", "faturar", "faturamento", "vender", "venda", "vendas", "salário", "milhão", "milhões", "mil reais", "r$", "pix", "renda"]
    static let turnWords = ["mas", "só que", "porém", "entretanto", "acontece que", "o problema", "só tem um"]
    static let curiosity = ["sabia que", "você sabia", "imagina", "olha só", "presta atenção", "segredo", "ninguém te conta", "o que ninguém"]

    /// pacote: suave (discreto, como antes) ou viral (mais efeitos, estilo Reels/TikTok)
    static func pack(_ p: EditParams) -> String { p.sfxPack == "auto" ? (p.style == "B" ? "viral" : "suave") : p.sfxPack }

    static func limits(_ p: EditParams) -> (perMin: Double, spacing: Double) {
        var (perMin, spacing) = density[p.style] ?? (6, 2.0)
        if pack(p) == "viral" { perMin = max(perMin, 14); spacing = min(spacing, 1.2) }
        var pm = max(1, Int(Double(perMin) * (1 + 0.5 * Double(max(-1, min(1, p.sfxAmount))))))
        if p.sfx == "on" && p.style != "B" { pm = max(pm, 8) }
        return (Double(pm), spacing)
    }

    static func plan(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline) -> [SfxEvent] {
        let p = plan.params
        var chosen: [SfxEvent] = []
        // os que você colocou entram sempre
        for m in p.sfxManual {
            if let t = tl.mapTime(m.srcT), let g = baseGain[m.kind] {
                chosen.append(SfxEvent(t: (t * 1000).rounded() / 1000, kind: m.kind, gainDb: ((p.sfxLevelDb + g) * 10).rounded() / 10, reason: "colocado por você"))
            }
        }
        if p.sfx == "off" || (p.sfx == "auto" && p.sfxAmount <= -2) { return chosen.sorted { $0.t < $1.t } }
        let style = p.style
        let viral = pack(p) == "viral"
        let (pmD, spacing) = limits(p)
        let perMin = Int(pmD)
        let sidOf = TimelineBuilder.wordSentenceMap(an)
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let starts = tl.clipOutStarts()
        var firstOut: [Int: Double] = [:]
        var wordOut: [(Int, Double)] = []
        for (c, o) in zip(tl.clips, starts) {
            for (i, w) in tr.words.enumerated() where c.srcIn <= w.start && w.end <= c.srcOut + 1e-3 {
                let t = o + w.start - c.srcIn
                wordOut.append((i, t))
                if let sid = sidOf[i] { if firstOut[sid] == nil || t < firstOut[sid]! { firstOut[sid] = t } }
            }
        }
        var cands: [(Int, Double, String, String)] = []
        if let first = tl.clips.first, first.label == "teaser" {
            cands.append((0, max(0.8, first.duration - 0.18), "whoosh", "virada do teaser para o vídeo"))
            if viral { cands.append((0, 0.03, "impact", "pancada na abertura do gancho")) }
        }
        if let tt = tl.title { cands.append((1, tt.start, viral ? "typing" : "pop", "texto do gancho aparece")) }
        if let c0 = plan.structure["conclusao"]?.first, let tf = firstOut[c0], tf > 4 {
            cands.append((1, max(0.2, tf - 1.25), "riser", "subida antes da conclusão"))
            if style == "B" || viral { cands.append((3, tf, viral ? "vineboom" : "boom", "impacto na virada para a conclusão")) }
            else if style == "A" { cands.append((3, tf, "braam", "impacto de cinema na conclusão")) }
        }
        if let last = plan.order.last, let t = firstOut[last], style != "A" || viral {
            let txt = S[last]!.text.lowercased()
            if ["comenta", "segue", "compartilha", "salva", "manda", "link"].contains(where: { txt.contains($0) }) {
                cands.append((2, t + 0.05, viral ? "notify" : "ding", "chamada para ação no final"))
            }
        }
        for sid in plan.order where S[sid]!.has("list_item") {
            if let t = firstOut[sid] { cands.append((2, max(0, t - 0.04), style == "B" || viral ? "pop" : "tick", "início de item da lista")) }
        }
        // B-roll: sopro na entrada do vídeo, obturador na foto
        if p.brollRhythm == "palavra" {
            // ritmo rápido: um sopro curto a cada imagem que entra (fora da conta de densidade)
            var lastT = -1.0
            for (k, b) in tl.broll.enumerated() where b.outStart - lastT >= 0.45 && b.outStart > 0.2 && !p.sfxSkip.contains(where: { abs($0 - b.outStart) < 0.3 }) {
                let kind = b.kind == "word" ? "impact" : (b.kind == "image" && k % 3 == 2 ? "camera" : "swoosh")
                chosen.append(SfxEvent(t: ((max(0, b.outStart - 0.06)) * 1000).rounded() / 1000, kind: kind, gainDb: ((p.sfxLevelDb + baseGain[kind]! - 3) * 10).rounded() / 10, reason: "entrada de imagem (ritmo por palavra)"))
                lastT = b.outStart
            }
        } else {
            for b in tl.broll { cands.append((3, max(0, b.outStart - 0.12), b.kind == "image" ? "camera" : "swoosh", "entrada do B-roll")) }
        }
        // palavras que pedem efeito (pacote viral)
        if viral {
            for sid in plan.order {
                guard let s = S[sid], let t = firstOut[sid] else { continue }
                let low = " " + TextUtil.norm(s.text) + " "
                if curiosity.contains(where: { low.contains(" \($0) ") }) || s.text.trimmingCharacters(in: .whitespaces).hasSuffix("?") { cands.append((3, max(0, t - 0.05), "notify", "pergunta / curiosidade")) }
                if let tw = turnWords.first(where: { low.hasPrefix(" \($0) ") }), s.wordIdx.count >= 4 { cands.append((3, max(0, t - 0.08), "scratch", "virada (\"\(tw)\")")) }
                if s.has("emphasis") || s.has("key_message") { cands.append((4, t, "vineboom", "frase de impacto")) }
            }
            for (i, t) in wordOut {
                let w = TextUtil.norm(tr.words[i].text)
                if moneyWords.contains(w) || w.hasPrefix("r$") { cands.append((4, max(0, t - 0.02), "cash", "fala de dinheiro (\"\(tr.words[i].text)\")")) }
            }
        }
        for (k, (c, o)) in zip(tl.clips, starts).enumerated() where k > 0 {
            if c.transitionIn == "dissolve" { cands.append((2, max(0, o - 0.2), "whoosh", "transição entre seções")) }
            else if (style == "B" || viral) && c.zoomStart > 1.1 && c.label != "split" { cands.append((5, o, k % 3 == 0 && viral ? "glitch" : "swoosh", "corte com zoom")) }
        }
        let limit = max(1, Int(Double(perMin) * max(tl.duration, 1) / 60 + 0.5)) + chosen.count
        let rhythm = Set(chosen.filter { $0.reason.contains("ritmo") }.map(\.t))
        var used: [String: Int] = [:]
        for (_, t, kind, why) in cands.sorted(by: { ($0.0, $0.1) < ($1.0, $1.1) }) {
            if (t < 0.8 && kind != "impact") || t > tl.duration - 0.3 { continue }
            if p.sfxSkip.contains(where: { abs($0 - t) < 0.3 }) { continue }
            if chosen.contains(where: { abs(t - $0.t) < ($0.reason == "colocado por você" || rhythm.contains($0.t) ? 0.4 : spacing) }) { continue }
            if ["vineboom", "cash", "scratch", "notify", "glitch"].contains(kind) && used[kind, default: 0] >= 3 { continue }   // não cansar
            if chosen.count >= limit { break }
            used[kind, default: 0] += 1
            chosen.append(SfxEvent(t: (t * 1000).rounded() / 1000, kind: kind, gainDb: ((p.sfxLevelDb + baseGain[kind]!) * 10).rounded() / 10, reason: why))
        }
        return chosen.sorted { $0.t < $1.t }
    }
}
