import Foundation

/// Estilo "Diário" (como o Reels do 3º dia pós-cirurgia): selo da série no canto, ilustrações animadas em tela cheia
/// nas palavras certas, desfoque quando a fala é sobre visão borrada e chamada final em pílula.
enum DiaryPlanner {
    /// ilustrações animadas (StyleFxRenderer "st_il", cena em `icon`)
    static let scenes: [(id: String, name: String)] = [
        ("grafico", "Gráfico sobe e desce"), ("linha", "Não é linha reta"), ("janela", "Janela fechando"), ("por_do_sol", "Pôr do sol"),
        ("sol", "Sol"), ("lampada", "Luz acesa"), ("celular", "Celular com horário e checklist"), ("olho", "Olho piscando"),
        ("lua", "Lua e sono"), ("haltere", "Treino"), ("agua", "Copo de água"), ("calendario", "Calendário"),
        ("coracao", "Coração batendo"), ("alerta", "Alerta"), ("check", "Deu certo"), ("crescimento", "Crescimento"),
    ]
    static func sceneName(_ id: String) -> String { scenes.first { $0.id == id }?.name ?? id }

    /// palavras (sem acento, minúsculas, começo da palavra) que chamam cada cena; a ordem é a prioridade
    static let triggers: [(String, [String])] = [
        ("linha", ["linha reta", "nao e linear", "nao segue uma linha", "linear", "evolucao", "progresso"]),
        ("grafico", ["dias bons", "dias dificeis", "altos e baixos", "oscil", "sobe e desce", "instavel", "varia"]),
        ("janela", ["esconder", "escondid", "trancad", "fechad", "cortina", "persiana", "no escuro", "quarto escuro"]),
        ("por_do_sol", ["a tarde", "de tarde", "fim do dia", "final do dia", "entardecer", "anoitecer"]),
        ("lampada", ["luz", "lampada", "claridade", "iluminac", "abajur", "brilho"]),
        ("sol", ["sol", "solar", "ensolarad", "calor"]),
        ("celular", ["colirio", "horario", "alarme", "lembrete", "remedio", "rotina", "de hora em hora", "despertador"]),
        ("olho", ["olho", "visao", "enxerg", "vista", "oculos", "pupila", "retina", "cornea"]),
        ("lua", ["dormi", "dormindo", "sono", "descans", "cochil", "noite"]),
        ("haltere", ["trein", "academia", "musculac", "exercicio", "esforco", "malhar"]),
        ("agua", ["agua", "hidrat", "beber"]),
        ("calendario", ["semana", "mes ", "calendario", "dias depois", "dia depois", "amanha"]),
        ("coracao", ["coracao", "amor", "carinho", "emocion"]),
        ("alerta", ["cuidado", "cautela", "atencao", "perigo", "evit", "proibid", "nao pode"]),
        ("check", ["consegui", "deu certo", "resolvid", "liberad", "tranquilo", "melhorou"]),
        ("crescimento", ["crescer", "cresceu", "resultado", "aumentar", "aumentou", "evoluir"]),
    ]
    static let blurWords = ["borrad", "embacad", "turv", "desfocad", "sem foco", "fora de foco", "nublad", "embacando", "borrando"]

    /// estilo "Diário" completo: melhor tentativa, legenda pequena com palavra amarela, selo, ilustrações, desfoque e pílula final
    static func applyPreset(_ p: inout EditParams) {
        p.retakesStrict = true; p.forceKeep = []; p.cutMode = "auto"
        p.hookMode = "off"; p.coldOpen = "off"; p.hookTitle = false; p.hookCaptionTop = false
        p.captions = true; p.captionStyle = "diario"; p.captionKeywords = true; p.captionKeyColor = "#F2C230"; p.captionEmojis = false
        p.captionScale = 1; p.captionOffset = 0; p.captionCase = "auto"
        p.illustrations = true; p.seriesTag = p.seriesTag.isEmpty ? "auto" : p.seriesTag; p.ctaPill = true; p.endCard = ""
        p.cards = false; p.fx = false; p.styles = false; p.stickers = false; p.liveUI = false; p.cardsManual = nil
        p.broll = "off"                       // só as suas fotos e vídeos (Mídias), que a IA põe nos momentos certos
        p.transitions = "off"; p.sfx = "off"; p.progressBar = false
        p.grade = "neutral"; p.faceTracking = true
    }

    static func fold(_ s: String) -> String { s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR")).lowercased() }

    /// acha a palavra (índice no transcript) onde o gatilho começa, dentro da frase
    static func hit(_ words: [Word], _ idx: [Int], _ keys: [String]) -> Int? {
        let toks = idx.map { (i: $0, w: " " + fold(words[$0].text).trimmingCharacters(in: .punctuationCharacters)) }
        let full = toks.map(\.w).joined()
        for k in keys {
            guard let r = full.range(of: " " + k) else { continue }
            let pos = full.distance(from: full.startIndex, to: r.lowerBound)
            var acc = 0
            for t in toks { if acc + t.w.count > pos { return t.i }; acc += t.w.count }
        }
        return nil
    }

    static func plan(_ tr: Transcript, _ an: Analysis, _ tl: Timeline, _ p: EditParams, llm: LLMClient?, log: inout [String]) async -> [MotionCard] {
        var out: [MotionCard] = []
        let d = tl.duration
        let sents = an.sentences.sorted { $0.start < $1.start }
        var busy: [(Double, Double)] = (tl.cards ?? []).map { ($0.start, $0.end) } + tl.broll.map { ($0.outStart, $0.outEnd) }
        if let t = tl.title { busy.append((t.start, t.end)) }
        let firstOut = sents.compactMap { tl.mapTime($0.start + 0.02) }.min() ?? 0

        // selo da série no canto (ex.: "3º DIA | PÓS-CIRURGIA")
        let tag = p.seriesTag.trimmingCharacters(in: .whitespaces)
        if !tag.isEmpty {
            var label: (String, String)? = nil
            if tag.lowercased() == "auto" {
                label = seriesFromSpeech(sents.prefix(4).map(\.text).joined(separator: " "))
                if label == nil, let llm {
                    label = try? await LLMClient.withDeadline(20) { try await askSeries(llm, sents.prefix(4).map(\.text).joined(separator: " ")) }
                }
            } else {
                let parts = tag.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                label = parts.count == 2 ? (parts[0], parts[1]) : ("", parts[0])
            }
            if let l = label, !(l.0 + l.1).isEmpty {
                var c = MotionCard(kind: "st_serie", start: max(0.05, firstOut), end: min(d, max(firstOut, 0) + 4.2), push: 0)
                c.highlight = l.0.uppercased(); c.title = l.1.uppercased(); c.icon = "👁"
                if c.title.range(of: "CIRURG|OLH|VIS", options: .regularExpression) == nil { c.icon = "" }
                out.append(c)
                log.append("Selo da série: \(c.highlight) \(c.title)")
            }
        }

        // ilustrações animadas
        if p.illustrations {
            let maxN = max(1, Int(d / 9))
            var used: [String: Int] = [:]
            var lastEnd = -10.0
            var ill: [MotionCard] = []
            for s in sents where ill.count < maxN {
                let idx = s.wordIdx.filter { tr.words.indices.contains($0) }
                guard !idx.isEmpty else { continue }
                for (scene, keys) in triggers {
                    guard (used[scene] ?? 0) < 2, let wi = hit(tr.words, idx, keys), let t0 = tl.mapTime(tr.words[wi].start + 0.01) else { continue }
                    let a = max(0.3, t0 - 0.15)
                    let endSrc = tl.mapTime(s.end - 0.02) ?? (a + 2.4)
                    let e = min(d - 0.3, max(a + 1.8, min(a + 3.0, endSrc + 0.3)))
                    guard e - a >= 1.6, a > lastEnd + 5, a > firstOut + 4.5, a < d - 4.5 else { continue }
                    if busy.contains(where: { a < $0.1 + 0.2 && $0.0 < e + 0.2 }) { continue }
                    var c = MotionCard(kind: "st_il", start: (a * 1000).rounded() / 1000, end: (e * 1000).rounded() / 1000, push: 0)
                    c.icon = scene
                    ill.append(c); busy.append((a, e)); lastEnd = e; used[scene, default: 0] += 1
                    break
                }
            }
            out += ill
            if !ill.isEmpty { log.append("Ilustrações animadas: " + ill.map { sceneName($0.icon) }.joined(separator: ", ")) }

            // visão borrada: o vídeo desfoca enquanto você fala disso
            for s in sents {
                let idx = s.wordIdx.filter { tr.words.indices.contains($0) }
                guard let wi = hit(tr.words, idx, blurWords), let t0 = tl.mapTime(tr.words[wi].start) else { continue }
                let e = min(d - 0.1, (tl.mapTime(tr.words[wi].end) ?? t0 + 0.6) + 0.9)
                if busy.contains(where: { t0 < $0.1 && $0.0 < e }) { continue }
                out.append(MotionCard(kind: "st_borrado", start: (max(0, t0 - 0.1) * 1000).rounded() / 1000, end: (e * 1000).rounded() / 1000, push: 0))
                busy.append((t0, e))
            }
        }

        // chamada final em pílula ("💬 Comenta sua dúvida | 🔖 Salva")
        if p.ctaPill && d > 8 {
            var c = MotionCard(kind: "st_cta", start: ((d - 4.2) * 1000).rounded() / 1000, end: d, push: 0)
            c.title = "Comenta sua dúvida"; c.sub = "Salva"
            out.append(c)
        }
        return out.sorted { $0.start < $1.start }
    }

    static let ordinals = ["primeiro": 1, "segundo": 2, "terceiro": 3, "quarto": 4, "quinto": 5, "sexto": 6, "setimo": 7, "oitavo": 8, "nono": 9, "decimo": 10]

    /// "terceiro dia depois da minha cirurgia" → ("3º DIA", "PÓS-CIRURGIA"); "dia 12 do desafio" → ("DIA 12", "DO DESAFIO")
    static func seriesFromSpeech(_ text: String) -> (String, String)? {
        let t = fold(text)
        let ord = ordinals.keys.joined(separator: "|")
        if let m = t.range(of: #"\b("# + ord + #"|\d{1,3})\s*(o|º)?\s+dia\s+(depois|apos|pos)\s+d[aoe]s?\s+(minha |meu |nossa |nosso )?([a-z]+)"#, options: .regularExpression) {
            let s = String(t[m])
            let parts = s.split(separator: " ").map(String.init)
            let n = Int(parts[0].filter(\.isNumber)) ?? ordinals[parts[0]] ?? 1
            let what = parts.last ?? ""
            let orig = text.split(separator: " ").map { String($0).trimmingCharacters(in: .punctuationCharacters) }.first { fold($0) == what } ?? what
            return ("\(n)º DIA", "PÓS-" + orig.uppercased())
        }
        if let m = t.range(of: #"\bdia\s+(\d{1,3})\s+(d[aoe]s?\s+[a-z]+)"#, options: .regularExpression) {
            let parts = String(t[m]).split(separator: " ").map(String.init)
            return ("DIA \(parts[1])", parts.dropFirst(2).joined(separator: " ").uppercased())
        }
        return nil
    }

    static func askSeries(_ llm: LLMClient, _ text: String) async throws -> (String, String)? {
        let sys = """
        Você cria o selo de série de um Reels (canto superior). Se o começo da fala indicar uma série, um dia de jornada, um episódio ou um tema recorrente, devolva duas partes curtas em português: "destaque" (1 a 2 palavras, ex.: "3º DIA", "EP. 4", "DICA") e "texto" (1 a 2 palavras, ex.: "PÓS-CIRURGIA", "DE TREINO"). Use só o que está na fala. Se não houver, devolva vazio.
        Responda {"destaque":"","texto":""}
        """
        let o = try await llm.completeJSON(system: sys, user: text)
        let a = ((o["destaque"] as? String) ?? "").trimmingCharacters(in: .whitespaces), b = ((o["texto"] as? String) ?? "").trimmingCharacters(in: .whitespaces)
        return a.isEmpty && b.isEmpty ? nil : (a, b)
    }
}
