import Foundation

/// A IA escolhe sozinha 2 a 4 estilos de edição (texto atrás, título misto, sol, faixa…) para os momentos mais fortes
/// do vídeo, sem repetir estilo e sem cruzar com cartões, B-rolls ou o título do gancho.
enum StylePlanner {
    /// estilos que entram sozinhos (o objeto no dedo e o esqueleto dependem de gesto ou corpo inteiro, ficam no manual)
    static let autoKinds = ["st_titulo", "st_atras", "st_recorte", "st_colagem", "st_sol", "st_faixa", "st_nuvem", "st_contorno", "st_rosto", "st_explosao", "st_ondas", "st_dolly"]

    static func plan(_ an: Analysis, _ tl: Timeline, llm: LLMClient?, log: inout [String]) async -> [MotionCard] {
        let sents = an.sentences.sorted { $0.start < $1.start }.filter { tl.mapTime($0.start + 0.05) != nil && $0.text.split(separator: " ").count >= 3 }
        guard sents.count >= 2 else { return [] }
        let want = tl.duration < 20 ? 2 : tl.duration < 45 ? 3 : 4
        var raw: [(Int, MotionCard)] = []
        if let llm {
            do { raw = try await LLMClient.withDeadline(30) { try await askAI(llm, sents, want: want) } }
            catch { log.append("Estilos: a IA não respondeu (\(error.localizedDescription)); usei as regras.") }
        }
        if raw.count < want { raw += rules(sents, want: want - raw.count, avoid: Set(raw.map(\.0)), used: Set(raw.map(\.1.kind))) }
        let out = place(raw, sents, tl, max: want)
        if !out.isEmpty { log.append("Estilos automáticos: " + out.map { (StyleFxRenderer.info($0.kind)?.name ?? $0.kind) + ($0.title.isEmpty ? "" : " \"\($0.title)\"") }.joined(separator: "; ")) }
        return out
    }

    static func askAI(_ llm: LLMClient, _ sents: [Sentence], want: Int) async throws -> [(Int, MotionCard)] {
        let list = sents.enumerated().map { "\($0.offset): \($0.element.text)" }.joined(separator: "\n")
        let sys = """
        Você é diretor de arte de Reels. Escolha os \(want) momentos mais fortes do vídeo e um estilo visual DIFERENTE para cada um, usando só palavras e ideias das frases (não invente números ou nomes). Português do Brasil.
        Estilos: st_titulo (título de abertura com fontes misturadas, combina com a 1ª ou 2ª frase), st_atras (palavras gigantes atrás da pessoa, frase de impacto), st_recorte (letras de bilhete recortadas, algo diferente/surpreendente), st_colagem (colagem em papel, ideia criativa), st_sol (círculo de luz, frase calma ou reflexiva), st_faixa (faixa diagonal, ação, esporte, movimento, velocidade), st_nuvem (nuvem de palavras, quando cita vários conceitos), st_contorno (contorno desenhado à mão, algo pessoal ou divertido), st_rosto (rastreio do rosto, tecnologia, olhar, atenção), st_explosao (explosão de ícones, quando cita muitas coisas, ferramentas ou recursos), st_ondas (ondas de som, quando fala de som, música, áudio ou voz), st_dolly (aproximação lenta, frase final ou emocionante).
        Textos: st_atras → "titulo" 1 a 3 palavras e "destaque" com uma palavra curta dele para riscar (opcional, só se fizer sentido); st_titulo → "titulo" 1 a 2 palavras, "texto" palavrinha de ligação (das, do, com), "destaque" palavra final; st_recorte e st_colagem → "titulo" 1 a 2 palavras; st_sol → "texto" 2 a 4 palavras; st_faixa → "titulo" 2 a 3 palavras e "texto" frase curta; st_nuvem → "itens" 5 a 7 palavras e "titulo" 2 palavras; st_contorno → "titulo" 2 a 4 palavras; st_ondas → "itens" 3 nomes de sons em caixa alta; st_rosto, st_explosao e st_dolly não têm texto.
        Responda {"estilos":[{"frase":0,"estilo":"st_titulo","titulo":"","texto":"","destaque":"","itens":[]}]}
        """
        let out = try await llm.completeJSON(system: sys, user: "Frases:\n\(list)")
        guard let arr = out["estilos"] as? [[String: Any]] else { return [] }
        var res: [(Int, MotionCard)] = []
        var used = Set<String>()
        for o in arr {
            guard let i = (o["frase"] as? Int) ?? (o["frase"] as? String).flatMap(Int.init), sents.indices.contains(i),
                  let k = o["estilo"] as? String, autoKinds.contains(k), !used.contains(k) else { continue }
            used.insert(k)
            var c = MotionCard(kind: k, start: 0, end: 0, push: 0)
            c.title = (o["titulo"] as? String) ?? ""; c.highlight = (o["destaque"] as? String) ?? ""
            let texto = (o["texto"] as? String) ?? ""
            c.items = ((o["itens"] as? [String]) ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            fill(&c, texto: texto, sentence: sents[i].text)
            res.append((i, c))
        }
        return res
    }

    /// completa o texto que faltar com as palavras fortes da frase
    static func fill(_ c: inout MotionCard, texto: String, sentence: String) {
        let kw = sentence.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }
            .filter { $0.count > 3 && !MotionCards.stop.contains($0.lowercased()) }.sorted { $0.count > $1.count }
        switch c.kind {
        case "st_titulo":
            if c.title.isEmpty { c.title = kw.first ?? "O começo" }
            c.sub = texto
            c.top = c.highlight.isEmpty ? (kw.dropFirst().first ?? "") : c.highlight
            c.highlight = ""; c.tag = "1"
        case "st_sol": c.title = texto.isEmpty ? kw.prefix(3).joined(separator: " ").lowercased() : texto
        case "st_faixa": if c.title.isEmpty { c.title = kw.prefix(2).joined(separator: " ") }; c.sub = texto
        case "st_nuvem":
            if c.items.count < 4 { c.items = Array(kw.prefix(6)).map { $0.uppercased() } }
            if c.title.isEmpty { c.title = kw.first ?? "" }
        case "st_rosto", "st_explosao", "st_dolly": c.title = ""; c.items = []
        case "st_ondas": if c.items.isEmpty { c.items = ["WHOOSH", "IMPACTO", "POP"] }
        default: if c.title.isEmpty { c.title = kw.prefix(2).joined(separator: " ") }
        }
        c.end = c.kind == "st_dolly" || c.kind == "st_explosao" ? 3 : 4
    }

    /// sem IA: abertura com título misto, fechamento com aproximação e o meio pelos temas das frases
    static func rules(_ sents: [Sentence], want: Int, avoid: Set<Int>, used: Set<String>) -> [(Int, MotionCard)] {
        var out: [(Int, MotionCard)] = []
        var used = used
        func add(_ i: Int, _ k: String) {
            guard out.count < want, !avoid.contains(i), !used.contains(k), !out.contains(where: { $0.0 == i }) else { return }
            var c = MotionCard(kind: k, start: 0, end: 0, push: 0)
            fill(&c, texto: "", sentence: sents[i].text)
            out.append((i, c)); used.insert(k)
        }
        add(0, "st_titulo")
        for (i, s) in sents.enumerated() {
            let t = s.text.lowercased()
            if t.range(of: #"\b(som|sons|música|musica|áudio|audio|voz|barulho)\b"#, options: .regularExpression) != nil { add(i, "st_ondas") }
            else if t.range(of: #"\b(calma|calmo|paz|respir|leve|limpo|tranquil|silêncio)"#, options: .regularExpression) != nil { add(i, "st_sol") }
            else if t.range(of: #"\b(corr|treino|esporte|rápid|velocidade|movimento|academia)"#, options: .regularExpression) != nil { add(i, "st_faixa") }
        }
        if want - out.count >= 2, sents.count > 3 { add(sents.count - 1, "st_dolly") }
        let ranked = sents.indices.dropFirst().sorted { sents[$0].score > sents[$1].score }
        let cycle = ["st_atras", "st_recorte", "st_nuvem", "st_colagem", "st_explosao", "st_contorno"]
        var ci = 0
        for i in ranked where out.count < want {
            while ci < cycle.count && used.contains(cycle[ci]) { ci += 1 }
            guard ci < cycle.count else { break }
            let before = out.count
            add(i, cycle[ci])
            if out.count > before { ci += 1 }
        }
        return out
    }

    /// tempos no vídeo final, longe dos cartões, B-rolls, título e uns dos outros
    static func place(_ raw: [(Int, MotionCard)], _ sents: [Sentence], _ tl: Timeline, max: Int) -> [MotionCard] {
        var busy: [(Double, Double)] = (tl.cards ?? []).map { ($0.start, $0.end) } + tl.broll.map { ($0.outStart, $0.outEnd) }
        if let t = tl.title { busy.append((t.start, t.end)) }
        if let t = tl.cta { busy.append((t.start, t.end)) }
        var out: [MotionCard] = []
        for (i, c0) in raw.sorted(by: { sents[$0.0].start < sents[$1.0].start }) where out.count < max {
            let s = sents[i]
            guard let a0 = tl.mapTime(s.start + 0.02) else { continue }
            let a = Swift.max(0.15, a0)
            let want = c0.end > 0 ? c0.end : 4
            let e = Swift.min(a + want, (tl.mapTime(s.end - 0.02) ?? a + want) + 0.8, tl.duration - 0.2)
            guard e - a >= 1.8 else { continue }
            if busy.contains(where: { a < $0.1 + 0.3 && $0.0 < e + 0.3 }) { continue }
            var c = c0
            c.start = (a * 1000).rounded() / 1000; c.end = (e * 1000).rounded() / 1000
            out.append(c); busy.append((a, e))
        }
        return out
    }
}
