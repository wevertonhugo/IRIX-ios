import Foundation

/// Porte de nexora/hooks.py: ranking de ganchos.
enum Hooks {
    static let promise = [#"\bvou (te )?(mostrar|contar|ensinar|revelar)\b"#, #"\bmudou (a )?minha vida\b"#, #"\bminha vida melhorou\b"#,
                          #"\bem \d+ (dias|semanas|meses)\b"#, #"\bo (melhor|pior|maior)\b"#, #"\bnunca mais\b"#, #"\bfuncion\w*\b"#,
                          #"\bresultado\w*\b"#, #"\bsegredo\b"#, #"\bninguem (te )?(conta|fala)\b"#, #"\bpare de\b"#, #"\berro\w*\b"#,
                          #"\bverdade\b"#, #"\bfoi a melhor decisao\b"#, #"\bparei de\b"#]
    static let cta = [#"\bcomenta\w*\b"#, #"\bsegue\b"#, #"\bcompartilh\w*\b"#, #"\bsalva\b"#, #"\blink na bio\b"#, #"\bme conta\b"#]

    static func rank(_ tr: Transcript, _ an: Analysis, samples: [Float]?, sr: Double, vision: VisionData?, top: Int = 5) -> [HookCandidate] {
        let valid = an.sentences.filter { !$0.has("false_start") && !$0.has("retake") }
        var energies: [Int: Double] = [:]
        if let samples {
            for s in valid { energies[s.id] = VoiceActivity.energy(samples, sr: sr, s.start, s.end) }
        }
        let eVals = energies.values.filter { $0 > -90 }
        let eMed = VisionData.median(Array(eVals))
        var out: [HookCandidate] = []
        for s in valid {
            let toks = TextUtil.tokens(s.text)
            let low = TextUtil.stripAccents(TextUtil.norm(s.text))
            if toks.count < 3 { continue }
            var sc = 0.0
            var why: [String] = []
            if s.text.trimmingCharacters(in: .whitespaces).hasSuffix("?") { sc += 0.22; why.append("pergunta") }
            if toks.prefix(6).contains(where: { TextUtil.isDigits($0) || TextUtil.numberWords.contains($0) || ["cinco", "dez", "tres"].contains($0) }) {
                sc += 0.18; why.append("número/lista")
            }
            if promise.contains(where: { TextUtil.matches($0, low) }) { sc += 0.2; why.append("promessa/resultado") }
            let strong = toks.filter { TextUtil.strongWords.contains($0) }.count
            if strong > 0 { sc += min(0.15, 0.06 * Double(strong)); why.append("palavras fortes") }
            if low.split(separator: " ").contains("voce") || toks.contains("seu") || toks.contains("sua") { sc += 0.1; why.append("fala direta com você") }
            let dur = s.end - s.start
            if (5...16).contains(toks.count) && dur >= 1.5 && dur <= 5.5 {
                sc += 0.12; why.append(String(format: "curta (%.1fs)", dur))
            } else if dur > 7 { sc -= 0.15 }
            if !energies.isEmpty {
                let de = (energies[s.id] ?? -99) - eMed
                if de > 1.0 { sc += min(0.15, 0.05 * de); why.append(String(format: "voz enfática (+%.1f dB)", de)) }
            }
            if let vision {
                let q = vision.takeQuality(s.start, s.end)
                if q.rosto >= 0.8 { sc += 0.06; why.append("rosto visível") } else if q.rosto < 0.3 { sc -= 0.1 }
            }
            if TextUtil.matches(#"^\s*(\d+|um|dois|tres|quatro|cinco|seis|sete|oito|nove|dez)\s*[,.]"#, low) && s.start > 1.0 {
                sc -= 0.2; why.append("começa como item de lista (penalidade)")
            }
            if TextUtil.anaphoricStart.contains(toks[0]) { sc -= 0.25; why.append("depende do contexto anterior (penalidade)") }
            if cta.contains(where: { TextUtil.matches($0, low) }) { sc -= 0.5 }
            out.append(HookCandidate(sid: s.id, text: s.text, start: s.start, end: s.end, score: (max(0, sc) * 1000).rounded() / 1000, reasons: why))
        }
        out.sort { $0.score > $1.score }
        return Array(out.prefix(top))
    }
}
