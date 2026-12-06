import Foundation

/// Cortes de um vídeo longo: os melhores trechos viram Reels separados (como o Opus Clip)
struct ClipPick: Equatable {
    var sids: [Int]
    var start: Double
    var end: Double
    var score: Double          // nota de 0 a 10
    var title: String
}

enum ClipFinder {
    /// janelas de frases seguidas (20 a 60 s), começando por um bom gancho, sem sobreposição
    static func find(_ tr: Transcript, _ an: Analysis, count: Int, minLen: Double = 20, maxLen: Double = 60) -> [ClipPick] {
        let S = an.sentences.sorted { $0.start < $1.start }
        guard !S.isEmpty else { return [] }
        let hookScore = Dictionary(an.hooks.map { ($0.sid, $0.score) }, uniquingKeysWith: max)
        let maxHook = max(0.001, an.hooks.map(\.score).max() ?? 0.001)
        let maxSent = max(0.001, S.map(\.score).max() ?? 0.001)
        var cands: [ClipPick] = []
        for i in S.indices {
            var j = i
            var best: (Int, Double)? = nil
            while j < S.count {
                let len = S[j].end - S[i].start
                if len > maxLen { break }
                if len >= minLen {
                    // fecha melhor numa frase que termina (ponto final) e com pausa depois
                    let closes = S[j].text.hasSuffix(".") || S[j].text.hasSuffix("!") || S[j].text.hasSuffix("?")
                    let gap = j + 1 < S.count ? S[j + 1].start - S[j].end : 1
                    let q = (closes ? 0.15 : 0) + min(0.15, gap * 0.1) - abs(len - 40) / 200
                    if best == nil || q > best!.1 { best = (j, q) }
                }
                j += 1
            }
            guard let (end, closeQ) = best else { continue }
            let win = Array(S[i...end])
            let content = win.map(\.score).reduce(0, +) / Double(win.count) / maxSent
            let hook = (hookScore[S[i].id] ?? S[i].score * 0.5) / maxHook
            let rel = max(0, min(1, 0.55 * hook + 0.4 * content + closeQ))
            cands.append(ClipPick(sids: win.map(\.id), start: S[i].start, end: S[end].end, score: (40 + 60 * rel).rounded() / 10,
                                  title: HookTitle.headline(S[i].text)))
        }
        var out: [ClipPick] = []
        for c in cands.sorted(by: { $0.score > $1.score }) where out.count < count {
            if out.allSatisfy({ c.end <= $0.start + 1 || c.start >= $0.end - 1 }) { out.append(c) }
        }
        return out.sorted { $0.start < $1.start }
    }
}

/// figurinhas automáticas pelo que você fala
enum StickerPlanner {
    static let rules: [(pattern: String, text: String)] = [
        (#"\b(errad[oa]s?|não faça|nunca faça|erro|evite)\b"#, "❌ Errado"),
        (#"\b(cert[oa]s?|correto|faça isso|o ideal)\b"#, "✅ Certo"),
        (#"\b(salv[ae]|guard[ae] esse|salvar)\b"#, "📌 Salva"),
        (#"\b(dica|truque|segredo)\b"#, "💡 Dica"),
        (#"\b(importante|atenção|cuidado|alerta)\b"#, "⚠️ Atenção"),
        (#"\b(coment[ae]|comentários?)\b"#, "💬 Comenta"),
        (#"\b(compartilh[ae]|manda pra|envie)\b"#, "📲 Manda"),
        (#"\b(primeiro|1º)\b"#, "1️⃣"), (#"\b(segundo|2º)\b"#, "2️⃣"), (#"\b(terceiro|3º)\b"#, "3️⃣"),
        (#"\b(dinheiro|lucro|faturamento|custo|economia)\b"#, "💰"),
        (#"\b(tempo|rápido|minutos)\b"#, "⏱️"),
    ]

    static func plan(_ tr: Transcript, _ an: Analysis, _ tl: Timeline) -> [StickerEvent] {
        var out: [StickerEvent] = []
        var last = -10.0
        var right = true
        for s in an.sentences.sorted(by: { $0.start < $1.start }) {
            guard let o = tl.mapTime(s.start + 0.05) else { continue }
            let low = s.text.lowercased()
            guard let r = rules.first(where: { low.range(of: $0.pattern, options: .regularExpression) != nil }) else { continue }
            guard o - last > 3.5 else { continue }
            // aparece na palavra que disparou a figurinha (se achar), senão no começo da frase
            var t = o
            for i in s.wordIdx where i < tr.words.count {
                if tr.words[i].text.lowercased().range(of: r.pattern, options: .regularExpression) != nil, let wt = tl.mapTime(tr.words[i].start) { t = wt; break }
            }
            let end = min(tl.duration - 0.1, t + 1.8)
            guard end - t > 0.6 else { continue }
            out.append(StickerEvent(text: r.text, start: t, end: end, x: right ? 0.74 : 0.26, y: 0.2))
            right.toggle()
            last = t
        }
        return out
    }
}

/// transições nos cortes entre frases (não em toda pausa cortada)
enum TransitionPlanner {
    static func apply(_ tl: inout Timeline, mode: String) -> Int {
        guard mode != "off", tl.clips.count > 1 else { return 0 }
        let kinds = mode == "auto" ? ["zoom", "flash", "chicote", "zoomblur", "glitch", "anel", "pb", "pontos"] : [mode]
        var n = 0
        var lastT = -10.0
        let starts = tl.clipOutStarts()
        for k in 1..<tl.clips.count {
            let c = tl.clips[k], p = tl.clips[k - 1]
            guard c.transitionIn == "cut", c.label != "teaser" else { continue }
            let continuous = abs(c.srcIn - p.srcOut) < 0.05
            let newSentence = c.sentenceId != p.sentenceId
            guard !continuous, newSentence, starts[k] - lastT > 3 else { continue }
            tl.clips[k].transitionIn = kinds[n % kinds.count]
            let tk = tl.clips[k].transitionIn
            tl.clips[k].transitionDur = tk == "pontos" ? 0.45 : tk == "chicote" ? 0.22 : tk == "anel" ? 0.4 : tk == "pb" ? 0.5 : tk == "zoomblur" ? 0.28 : 0.2
            lastT = starts[k]; n += 1
        }
        return n
    }
}
