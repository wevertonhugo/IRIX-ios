import Foundation

/// Porte de nexora/chat.py: pedidos em português viram ajustes. Regras determinísticas primeiro;
/// o que não for entendido vai para a IA externa (Anthropic), se configurada.
struct ChatResult {
    var params: EditParams
    var changes: [String] = []
    var branch = false
    var label = ""
    var understood = true
    var variants = false
    var reply = ""
}

struct ChatContext {
    var sentences: [Sentence] = []
    var timeline: Timeline? = nil
    var words: [Word] = []
}

enum Chat {
    static func has(_ t: String, _ pats: String...) -> Bool { pats.contains { TextUtil.matches($0, t) } }

    static func groups(_ pattern: String, _ text: String, ci: Bool = false) -> [[String?]] {
        guard let re = try? NSRegularExpression(pattern: pattern, options: ci ? [.caseInsensitive] : []) else { return [] }
        let ns = text as NSString
        return re.matches(in: text, range: NSRange(location: 0, length: ns.length)).map { m in
            (0..<m.numberOfRanges).map { i in m.range(at: i).location == NSNotFound ? nil : ns.substring(with: m.range(at: i)) }
        }
    }

    static func first(_ pattern: String, _ text: String, ci: Bool = false) -> [String?]? { groups(pattern, text, ci: ci).first }

    static func replaceCI(_ text: String, _ old: String, _ new: String) -> String {
        text.replacingOccurrences(of: NSRegularExpression.escapedPattern(for: old), with: NSRegularExpression.escapedTemplate(for: new), options: [.regularExpression, .caseInsensitive])
    }

    static func findSentence(_ sentences: [Sentence], _ quote: String) -> Sentence? {
        let q = TextUtil.stripAccents(quote.lowercased()).trimmingCharacters(in: .whitespaces)
        var best: Sentence? = nil, score = 0.0
        for s in sentences {
            let st = TextUtil.stripAccents(s.text.lowercased())
            let sc = st.contains(q) ? 1.0 : Double(SeqMatch.longestMatch(q, st)) / Double(max(1, q.count))
            if sc > score { best = s; score = sc }
        }
        return score >= 0.7 ? best : nil
    }

    static func num(_ x: String) -> Double { Double(x.replacingOccurrences(of: ",", with: ".")) ?? 0 }

    static let Q = #"["“”']([^"“”']{2,})["“”']"#

    static func detailed(_ raw: String, _ t: String, _ p: inout EditParams, _ ch: inout [String], _ ctx: ChatContext) -> Set<String> {
        var used = Set<String>()
        let sents = ctx.sentences
        let tl = ctx.timeline
        for m in groups(#"(troc|troq|substitu|corrij|mud|alter)\w*[^"“”']{0,30}"# + Q + #"\s*(por|para|pra)\s*"# + Q, raw, ci: true) {
            guard let old = m[2], let new = m[4] else { continue }
            used.formUnion([old, new])
            Vocabulary.learn(old: old, new: new)
            var hits = 0
            if let tl {
                for ev in tl.captions where ev.wi >= 0 && ev.text.lowercased().contains(old.lowercased()) {
                    p.captionEdits[String(ev.wi)] = replaceCI(ev.text, old, new); hits += 1
                }
            }
            if hits == 0, let snt = findSentence(sents, old) {
                p.textFixes[String(snt.id)] = replaceCI(p.textFixes[String(snt.id)] ?? snt.text, old, new); hits += 1
            }
            ch.append("legenda: \"\(old)\" → \"\(new)\"" + (hits > 0 ? "" : " (texto não encontrado nas legendas)"))
        }
        for m in groups(#"(cort|remov|tir|apag|exclu)\w*[^"“”']{0,40}"# + Q, raw, ci: true) {
            guard let q = m[2], !used.contains(q) else { continue }
            used.insert(q)
            if let snt = findSentence(sents, q) {
                if !p.forceDrop.contains(snt.id) { p.forceDrop.append(snt.id) }
                p.forceKeep.removeAll { $0 == snt.id }
                ch.append("cortar a frase \"\(snt.text)\"")
            } else { ch.append("não encontrei a frase \"\(q)\" na fala") }
        }
        for m in groups(#"(volt|recoloq|restaur|inclu|devolv|reponh)\w*[^"“”']{0,40}"# + Q, raw, ci: true) {
            guard let q = m[2], !used.contains(q) else { continue }
            used.insert(q)
            if let snt = findSentence(sents, q) {
                if !p.forceKeep.contains(snt.id) { p.forceKeep.append(snt.id) }
                p.forceDrop.removeAll { $0 == snt.id }
                ch.append("recolocar a frase \"\(snt.text)\"")
            }
        }
        for m in groups(#"(cort|remov|tir|apag)\w*\s+(o trecho\s+)?(de|do|entre)\s+(\d+(?:[.,]\d+)?)\s*s?\w*\s+(a|até|ate|e)\s+(\d+(?:[.,]\d+)?)\s*(s|seg|segundos)?"#, t) {
            let a = num(m[4] ?? "0"), b = num(m[6] ?? "0")
            if let tl, b > a, let sa = tl.outToSrc(a), let sb = tl.outToSrc(b), sb > sa {
                p.dropRanges.append([sa, sb]); p.cutGaps.append([sa, sb])
                ch.append(String(format: "cortar o trecho de %gs a %gs", a, b))
            }
        }
        if has(t, #"(desfaz|restaur|volt)\w* (os |o )?(trechos?|cortes?) (manuais|que cortei|removidos?)"#) {
            p.dropRanges = []; p.forceDrop = []; p.cutGaps = []; ch.append("restaurar trechos e frases removidos manualmente")
        }
        if has(t, "mais quente", #"cor\w* quente"#, "tom quente") { p.temperature = min(1, p.temperature + 0.4); ch.append("cor mais quente") }
        if has(t, "mais fri[ao]", #"cor\w* fri[ao]"#, "tom frio", "mais azulad") { p.temperature = max(-1, p.temperature - 0.4); ch.append("cor mais fria") }
        if has(t, "(?<!voz )mais clar[oa]", "clareie", #"aument\w* (o )?brilho"#, "mais luz") && !TextUtil.matches("voz (mais )?clar", t) {
            p.brightness = min(0.2, p.brightness + 0.05); ch.append("imagem mais clara")
        }
        if has(t, "mais escur[oa]", "escureç", #"diminu\w* (o )?brilho"#) { p.brightness = max(-0.2, p.brightness - 0.05); ch.append("imagem mais escura") }
        if has(t, "mais contraste", #"aument\w* (o )?contraste"#) { p.contrast = min(1.4, p.contrast + 0.08); ch.append("mais contraste") }
        if has(t, "menos contraste", #"diminu\w* (o )?contraste"#) { p.contrast = max(0.7, p.contrast - 0.08); ch.append("menos contraste") }
        if has(t, "mais saturad", "cores? mais viv", #"mais cor\b"#) { p.saturation = min(2, p.saturation + 0.15); ch.append("cores mais saturadas") }
        if has(t, "menos saturad", "cores? mais suave", "dessatur") { p.saturation = max(0, p.saturation - 0.15); ch.append("cores menos saturadas") }
        if has(t, "preto e branco", "p&b", "monocrom") { p.grade = "bw"; ch.append("preto e branco") }
        if has(t, #"cor\w* (natural|original)"#, "tire o filtro", "sem filtro") {
            p.grade = "neutral"; p.brightness = 0; p.contrast = 1; p.saturation = 1; p.temperature = 0; ch.append("cor natural (sem filtro)")
        }
        if has(t, "voz mais alta", #"aument\w* (a |o volume da )?voz"#) { p.voiceGainDb = min(6, p.voiceGainDb + 2); ch.append(String(format: "voz +%g dB em relação à trilha", p.voiceGainDb)) }
        if has(t, "voz mais baixa", #"(abaix|diminu)\w* (a |o volume da )?voz"#) { p.voiceGainDb = max(-6, p.voiceGainDb - 2); ch.append(String(format: "voz %g dB", p.voiceGainDb)) }
        if has(t, #"(remov|reduz|tir|limp)\w* (o |os )?(ruido|barulho|chiado|vento)"#, "mais limp") { p.denoise = "forte"; ch.append("redução de ruído forte") }
        if has(t, "sem reducao de ruido", "audio original") { p.denoise = "off"; ch.append("sem redução de ruído") }
        if has(t, "legendas? (maior|maiores)", #"aument\w* (a |as )?legenda"#) { p.captionScale = min(1.6, ((p.captionScale + 0.15) * 100).rounded() / 100); ch.append("legendas maiores (\(Int(p.captionScale * 100))%)") }
        if has(t, "legendas? (menor|menores)", #"diminu\w* (a |as )?legenda"#) { p.captionScale = max(0.6, ((p.captionScale - 0.15) * 100).rounded() / 100); ch.append("legendas menores (\(Int(p.captionScale * 100))%)") }
        if has(t, "legendas? mais (para )?(acima|cima|alto)", #"(sub|lev)\w* (a |as )?legenda"#) || (t.contains("legend") && has(t, "mais (para )?(acima|pra cima)")) {
            p.captionOffset = max(-0.4, ((p.captionOffset - 0.04) * 1000).rounded() / 1000); ch.append("legendas mais acima")
        }
        if has(t, "legendas? mais (para )?(abaixo|baixo)", #"(desc|abaix)\w* (a |as )?legenda"#) || (t.contains("legend") && has(t, "mais (para )?(abaixo|pra baixo)")) {
            p.captionOffset = min(0.2, ((p.captionOffset + 0.04) * 1000).rounded() / 1000); ch.append("legendas mais abaixo")
        }
        if has(t, "mais efeitos?( sonoros?)?", "mais sons") { if p.sfx == "off" { p.sfx = "on" }; p.sfxAmount = min(1, p.sfxAmount + 1); ch.append("mais efeitos sonoros") }
        if has(t, "menos efeitos?( sonoros?)?", "menos sons") { p.sfxAmount = max(-1, p.sfxAmount - 1); ch.append("menos efeitos sonoros") }
        if has(t, "efeitos?( sonoros?)? mais (alt|fort)", #"aument\w* (os )?efeitos"#) { p.sfxLevelDb = min(-6, p.sfxLevelDb + 3); ch.append(String(format: "efeitos sonoros mais altos (%g dB)", p.sfxLevelDb)) }
        if has(t, "efeitos?( sonoros?)? mais (baix|suav)", #"(abaix|diminu)\w* (os )?efeitos"#) { p.sfxLevelDb = max(-30, p.sfxLevelDb - 3); ch.append(String(format: "efeitos sonoros mais baixos (%g dB)", p.sfxLevelDb)) }
        return used
    }

    static func interpret(_ text: String, base: EditParams, context: ChatContext = ChatContext()) -> ChatResult {
        var p = base
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        var t = TextUtil.stripAccents(raw.lowercased())
        var ch: [String] = []
        var res = ChatResult(params: p)

        if has(t, "tres versoes", "3 versoes", "versoes a,? b") { res.variants = true; ch.append("gerar versões A, B e C") }
        if has(t, "(segunda|outra|nova) versao", "crie uma versao", "versao alternativa") { res.branch = true }

        if has(t, "reels?", "tiktok", "shorts", "stories", "vertical", "9[:x/]16") { p.aspect = .vertical; ch.append("formato vertical 9:16") }
        else if has(t, "youtube(?! shorts)", "horizontal", "16[:x/]9", "widescreen") { p.aspect = .horizontal; ch.append("formato horizontal 16:9") }
        else if has(t, "4[:x/]5", "feed") { p.aspect = .portrait; ch.append("formato 4:5 (feed)") }
        else if has(t, "quadrado", "1[:x/]1") { p.aspect = .square; ch.append("formato quadrado 1:1") }

        let tDur = t.replacingOccurrences(of: #"(de|do|entre)\s+\d+(?:[.,]\d+)?\s*s?\w*\s+(a|até|ate|e)\s+\d+(?:[.,]\d+)?\s*(s\b|seg\w*)?"#, with: " ", options: .regularExpression)
        if let m = first(#"(\d+(?:[.,]\d+)?)\s*(s\b|seg|segundos)"#, tDur), let v = m[1] {
            p.targetDuration = num(v); ch.append(String(format: "duração alvo %.0fs", p.targetDuration!))
        } else if let m = first(#"(\d+(?:[.,]\d+)?)\s*(min|minuto)"#, tDur), let v = m[1] {
            p.targetDuration = num(v) * 60; ch.append(String(format: "duração alvo %.0fs", p.targetDuration!))
        }
        if has(t, "sem limite de duracao", "duracao livre") { p.targetDuration = nil; ch.append("sem duração alvo") }
        if has(t, "mais curt", "encurt", "reduz(a|ir) (a )?duracao") {
            if let cur = p.targetDuration { p.targetDuration = (cur * 0.75).rounded() }
            p.intensity = min(2, p.intensity + 1)
            ch.append("versão mais curta" + (p.targetDuration.map { String(format: " (alvo %.0fs)", $0) } ?? ""))
        }

        let fullT = t
        t = t.replacingOccurrences(of: #"legendas? (mais )?\w+"#, with: "legenda", options: .regularExpression)
        if has(t, "cinematograf", "elegant", "sofisticad", "premium") { p.style = "A"; ch.append("estilo A (cinematográfico/elegante)") }
        else if has(t, "dinamic", "impactant", "energ", "agitad", "viral") {
            if has(t, "mais impactante", "mais dinamic", "deixe? mais") {
                p.intensity = min(2, p.intensity + 1); ch.append("mais impacto (ritmo, zoom e cor)")
                if p.style != "B" && has(t, "dinamic") { p.style = "B"; ch.append("estilo B (dinâmico)") }
            } else { p.style = "B"; ch.append("estilo B (dinâmico/impactante)") }
        } else if has(t, "natural", "profissional", "sobri", "corporativ", "discret(o|a) no corte") {
            if !has(t, "cores? profissiona") { p.style = "C"; ch.append("estilo C (natural/profissional)") }
        }
        if has(t, "menos impactante", "mais calm", "mais suave", "mais lent") { p.intensity = max(-2, p.intensity - 1); ch.append("ritmo mais calmo") }
        t = fullT

        if has(t, #"(reduz|diminu)\w* (a )?(quantidade de )?cortes"#, "menos cortes", "menos picotad") { p.cutDensity = max(-2, p.cutDensity - 1); ch.append("menos cortes de ritmo") }
        if has(t, "cortes dinamic", "mais cortes", "cortes rapid") { p.cutDensity = min(2, p.cutDensity + 1); ch.append("mais cortes de ritmo") }

        let capStyles = ["moderna", "classica", "elegante", "karaoke"]
        if has(t, "sem legenda", #"remov\w* (as )?legenda"#, #"tir\w* (as )?legenda"#) { p.captions = false; ch.append("sem legendas") }
        else if has(t, #"(troc|troq|mud|alter)\w* (o )?(estilo|tipo|visual) (das|da) legenda"#, "outra legenda", "legenda diferente") {
            let cur = p.captionStyle != "auto" ? p.captionStyle : (Styles.all[p.style]?.captions ?? "karaoke")
            p.captionStyle = capStyles.firstIndex(of: cur).map { capStyles[($0 + 1) % capStyles.count] } ?? "moderna"
            p.captions = true; ch.append("legendas no estilo '\(p.captionStyle)'")
        } else {
            for name in capStyles where TextUtil.matches(#"legenda\w* \#(name)|\#(name)s? legenda|legenda\w* (estilo )?\#(name)"#, t) || (name == "moderna" && t.contains("legendas modernas")) {
                p.captionStyle = name; p.captions = true; ch.append("legendas '\(name)'"); break
            }
            if has(t, #"legenda\w* (classic|tradiciona|simples)"#) { p.captionStyle = "classica"; ch.append("legendas clássicas") }
            if has(t, "com legenda", #"adicion\w* (as )?legenda"#, "coloque (as )?legenda", #"legenda\w* mesmo assim"#) { p.captions = true; p.captionsForce = true; ch.append("com legendas (mesmo se o vídeo já tiver)") }
        }

        if has(t, "cores? profissiona", #"corrig\w* (as )?cor"#, #"color\w* profissional"#) { p.colorCorrect = true; ch.append("correção de cor e exposição") }
        if has(t, "sem (correcao de )?cor", "cores? originais") { p.colorCorrect = false; p.grade = "neutral"; ch.append("cores originais") }
        if has(t, "cores? vibrant", "mais saturad", "cores? vivas") { p.grade = "vivid"; ch.append("cores vibrantes") }

        if has(t, "sem (musica|trilha)", #"remov\w* (a )?(musica|trilha)"#) { p.music = false; p.musicPath = nil; ch.append("sem trilha") }
        else if has(t, "trilha", "musica de fundo", "com musica", "fundo musical") && !p.music {
            p.music = true; ch.append("trilha de fundo" + (p.musicPath == nil ? " (ambiente gerada no iPhone; escolha um arquivo para usar a sua)" : ""))
        }
        if has(t, "trilha (de fundo )?discret", "musica (de fundo )?discret", "musica baixa", "trilha baixa") { p.musicLevelDb = -21; ch.append("trilha discreta") }
        if has(t, "(musica|trilha) mais alta", #"aument\w* (a )?(musica|trilha)"#) { p.musicLevelDb = min(-12, p.musicLevelDb + 4); ch.append(String(format: "trilha em %.0f dB", p.musicLevelDb)) }
        if has(t, "(musica|trilha) mais baixa", #"(abaix|diminu)\w* (a )?(musica|trilha)"#) { p.musicLevelDb = max(-36, p.musicLevelDb - 4); ch.append(String(format: "trilha em %.0f dB", p.musicLevelDb)) }

        if has(t, "sem (o )?(estilo )?editor ao vivo", "sem paineis") { p.liveUI = false; ch.append("sem editor ao vivo") }
        else if has(t, "editor ao vivo", "paineis", "estilo ao vivo", "janela previa") { p.liveUI = true; ch.append("estilo editor ao vivo") }
        if has(t, "sem efeitos especiais", "sem holofote", "sem orbita") { p.fx = false; ch.append("sem efeitos especiais") }
        else if has(t, "efeitos especiais", "holofote", "documentario", "orbita", "widgets? de vidro", "texto atras") { p.fx = true; p.cards = true; ch.append("efeitos especiais") }
        if has(t, "sem cart(oes|ao)", #"(tir|remov)\w* (os )?cart(oes|ao)"#) { p.cards = false; ch.append("sem cartões animados") }
        else if has(t, "cart(oes|ao) animad", "com cart(oes|ao)", "estilo motion", "motion design") { p.cards = true; ch.append("cartões animados no topo") }
        if has(t, "sem efeitos? sonoros?", "sem whoosh") { p.sfx = "off"; ch.append("sem efeitos sonoros") }
        else if has(t, "com efeitos? sonoros?", #"adicion\w* efeitos? sonoros?"#) { p.sfx = "on"; ch.append("com efeitos sonoros sutis") }

        var specificBroll = false
        if let m = first(#"(remov|tir|apag)\w* (o |os )?b.?roll (d[aeo]s? |com |de )["“]?([^"”,.;]+?)["”]?\s*($|[,.;]| e )"#, t), let keyRaw = m[4], let tl = context.timeline {
            let key = TextUtil.stripAccents(keyRaw.trimmingCharacters(in: .whitespaces))
            for b in tl.broll where !key.isEmpty && TextUtil.stripAccents(b.query.lowercased()).contains(key) {
                specificBroll = true
                if b.manual { p.manualBroll.removeAll { abs($0.srcT - (b.srcT ?? -99)) <= 0.05 }; p.extraMedia.removeAll { $0 == b.page } }
                else if let sid = b.sentenceId, !p.brollSkip.contains(sid) { p.brollSkip.append(sid) }
                ch.append(String(format: "remover o B-roll \"%@\" (%.1fs)", b.query, b.outStart))
            }
        }
        if specificBroll {
        } else if has(t, "sem b.?roll", #"remov\w* (o |os )?b.?roll"#, #"tir\w* (o |os )?b.?roll"#, "sem imagens? de apoio") { p.broll = "off"; ch.append("sem B-roll") }
        else if has(t, #"(troc|troq|mud)\w* (o |os )?b.?roll"#, "outras? imagens? de apoio") { p.broll = "on"; p.brollSeed += 1; ch.append("trocar as imagens de B-roll") }
        else if has(t, "mais b.?roll", "mais imagens? de apoio") { p.broll = "on"; p.brollAmount = min(1, p.brollAmount + 1); ch.append("mais B-roll") }
        else if has(t, "menos b.?roll", "menos imagens? de apoio") { p.brollAmount = max(-1, p.brollAmount - 1); ch.append("menos B-roll") }
        else if has(t, "b.?roll", "imagens? de apoio", "imagens? de cobertura") { p.broll = "on"; ch.append("com B-roll") }
        if has(t, "nao (siga|acompanhe) (o|meu) rosto", "sem rastreamento") { p.faceTracking = false; ch.append("sem acompanhar o rosto") }

        if has(t, #"preserv\w* (minha|a) fala"#, "nao corte (a minha )?fala", "mantenha (tudo|minha fala)") { p.preserveSpeech = true; p.removeFillers = nil; ch.append("fala preservada (só remove falsos começos e repetições)") }
        if has(t, #"(cort|tir|remov|elimin)\w* (as |os |todas as |todos os )?(pausas|silencios|silêncios)"#, "sem (pausas|silencios|silêncios)( longos| longas)?", "pausas? (menores|mais curtas)", "menos (pausas|silencio|silêncio)") {
            p.silenceMode = "curto"; ch.append("silêncios cortados ao máximo (pausas curtas em todo o vídeo)")
        } else if has(t, "pausas? (naturais|normais|automaticas|automáticas)", #"volt\w* as pausas"#) { p.silenceMode = "auto"; ch.append("pausas automáticas (padrão do estilo)") }
        if has(t, "pausa antes da (ultima|frase final)", "pausa antes do final") { p.keepPauseBeforeFinal = true; ch.append("pausa antes da frase final preservada") }
        if has(t, #"destaqu\w* (a )?(ultima frase|frase final|final)"#, #"enfatiz\w* (o final|a frase final)"#) { p.highlightFinal = true; ch.append("frase final em destaque") }
        let usedQuotes = detailed(raw, t, &p, &ch, context)
        for m in groups(#"["“']([^"”']{4,})["”']"#, raw) {
            guard let q = m[1], !usedQuotes.contains(q), has(t, "preserv", "mantenha", "nao corte", "destaqu", "enfatiz") else { continue }
            if !p.preservePhrases.contains(q) { p.preservePhrases.append(q); ch.append("preservar \"\(q)\"") }
        }
        if has(t, #"remov\w* (os )?(vicios|muletas|e+h+s?)"#, #"tir\w* (os )?(vicios|muletas)"#) { p.removeFillers = true; p.preserveSpeech = false; ch.append("remover muletas de fala") }
        if has(t, "sem teaser", "sem gancho", #"tir\w* (o )?teaser"#) { p.hookMode = "off"; p.coldOpen = "auto"; ch.append("sem teaser de abertura") }
        else if has(t, #"mov\w* (o )?gancho"#, "gancho (para|pro) (o )?inicio sem repetir") { p.hookMode = "move"; p.coldOpen = "auto"; ch.append("gancho movido para o início") }
        else if has(t, "abertura forte", "teaser", "gancho (no|em destaque no) inicio", #"comec\w* com (o|a) (gancho|frase mais forte)"#) { p.hookMode = "teaser"; p.coldOpen = "auto"; ch.append("teaser com o gancho mais forte no início") }
        if let m = first(#"(use|usa|coloque|ponha|quero)\s+(a frase\s+)?["“]([^"”]{3,})["”]\s+(como|de|no)\s+gancho"#, raw, ci: true), let q = m[3], let snt = findSentence(context.sentences, q) {
            p.hookSid = snt.id; ch.append("gancho: \"\(snt.text)\"")
        }
        for cor in ["amarelo", "verde", "rosa", "roxo", "ciano", "laranja", "branco"] where TextUtil.matches(#"(destaque|legenda\w*|karaoke)\D{0,20}"# + cor, t) {
            p.captionHighlight = cor; ch.append("destaque das legendas em \(cor)"); break
        }
        if let m = first(#"enquadr\w* (mais )?(a |para a )?(esquerda|direita|centro)"#, t), let side = m[3] {
            p.cropX = ["esquerda": 0.2, "direita": 0.8, "centro": 0.5][side] ?? 0.5; ch.append("enquadramento à \(side)")
        }
        if let m = first(#"(?:texto|t[ií]tulo|chamada) do gancho[^:"“]*[:"“]\s*["“]?([^"”]+)["”]?"#, raw, ci: true), let v = m[1] {
            p.hookTitle = true; p.hookTitleText = v.trimmingCharacters(in: .whitespaces); ch.append("texto do gancho na tela: \"\(p.hookTitleText)\"")
        } else if has(t, #"(sem|tir\w*|remov\w*|apag\w*) (o )?(texto|t[ií]tulo|chamada) (do gancho|na tela)"#) { p.hookTitle = false; ch.append("sem texto do gancho na tela") }
        else if has(t, "(gancho|chamada|t[ií]tulo) (escrit[oa]|na tela)", #"escrev\w* o gancho"#, "(texto|t[ií]tulo) do gancho") { p.hookTitle = true; ch.append("texto do gancho na tela") }

        var eqp: String? = nil
        if has(t, "voz (mais )?(encorpad|grave|cheia|de r[aá]dio)", "mais grave(s)? na voz", "engrossa") { eqp = "encorpada" }
        else if has(t, "voz (mais )?(clara|n[ií]tida|limpa)", "mais clareza na voz", "voz de podcast") { eqp = "clara" }
        else if has(t, #"(menos|tir\w*|reduz\w*) (o )?(chiado|estridente|agudo)"#, "voz (mais )?suave") { eqp = "suave" }
        else if has(t, #"equaliza\w* (natural|normal|original)"#, #"(sem|tir\w*|remov\w*) (a )?equaliza"#) { eqp = "natural" }
        else if has(t, "(gravei|gravado|microfone) (no|do|com o) celular") { eqp = "celular" }
        else if has(t, "microfone de lapela", "(gravei|gravado) com lapela") { eqp = "lapela" }
        if let k = eqp, let preset = AudioEngine.eqPresets.first(where: { $0.0 == k }) { p.eqBands = preset.2; ch.append("equalização: \(preset.1)") }

        if has(t, "pode cortar (as )?frases", "corte (o|as frases) (que for|menos importantes?)", "pode tirar frases", "pode cortar (o que|partes)") {
            p.allowDropForDuration = true; ch.append("pode cortar frases de menor impacto para caber na duração")
        } else if has(t, "n[aã]o corte (nenhuma )?(frase|fala|nada)", #"mostr\w* tudo o que eu falei"#, #"preserv\w* toda a fala"#) {
            p.allowDropForDuration = false; p.removeFillers = false; p.preserveSpeech = true; ch.append("toda a fala preservada (só saem regravações e hesitações)")
        }

        if has(t, #"(sem|tir\w*|remov\w*|apag\w*|retir\w*) (a |essa |minha )?logo"#) { p.logoPath = nil; ch.append("logo removida deste vídeo") }
        else if t.contains("logo") {
            if has(t, #"logo\D{0,12}maior"#, #"aument\w* (a )?logo"#) { p.logoScale = min(2, ((p.logoScale + 0.2) * 100).rounded() / 100); ch.append("logo maior") }
            else if has(t, #"logo\D{0,12}menor"#, #"diminu\w* (a )?logo"#) { p.logoScale = max(0.5, ((p.logoScale - 0.2) * 100).rounded() / 100); ch.append("logo menor") }
            for (pat, k, lab) in [(#"(superior|em cima|no alto|topo)\D{0,8}esquerd"#, "tl", "canto superior esquerdo"), (#"(superior|em cima|no alto|topo)\D{0,8}direit"#, "tr", "canto superior direito"),
                                  (#"(inferior|embaixo|em baixo)\D{0,8}esquerd"#, "bl", "canto inferior esquerdo"), (#"(inferior|embaixo|em baixo)\D{0,8}direit"#, "br", "canto inferior direito"),
                                  (#"(superior|em cima|no alto|topo)\D{0,8}(centro|meio)"#, "tc", "topo, no centro"), (#"logo\D{0,15}(posi\w* )?autom"#, "auto", "posição automática")] where TextUtil.matches(pat, t) {
                p.logoPos = k; ch.append("logo: \(lab)"); break
            }
            if (p.logoPos != base.logoPos || p.logoScale != base.logoScale) && p.logoPath == nil { res.reply = "Este vídeo está sem logo. Para colocar, use o botão Logo." }
        }

        if has(t, "melhor (parte|take|tentativa|versao|trecho)", #"grava\w* (duplicad|repetid)"#, "(errar|errei|erro) (a |na )?grava", #"fal\w* (duplicad|repetid)"#, "tire as repeti", #"remov\w* (as )?repeti"#, #"repeti\w* (a|as) (frase|fala)"#) {
            p.retakesStrict = true; p.forceKeep = []
            ch.append("regravações: fica só a melhor tentativa de cada fala (inclusive repetições parecidas, não só idênticas)")
        }

        res.params = p
        res.changes = ch
        res.understood = !ch.isEmpty
        if res.branch { res.label = "Nova versão: " + (ch.isEmpty ? String(raw.prefix(40)) : ch.joined(separator: ", ")) }
        if res.understood { res.reply = "Entendido:\n" + ch.map { "• \($0)" }.joined(separator: "\n") }
        else if res.reply.isEmpty {
            res.reply = "Não consegui traduzir esse pedido em ajustes. Exemplos: \"deixe mais impactante\", \"reduza a quantidade de cortes\", \"troque o estilo das legendas\", \"preserve a pausa antes da última frase\", \"crie uma segunda versão mais elegante\", \"30 segundos para reels\". Configure a IA externa em Ajustes para pedidos livres."
        }
        return res
    }
}
