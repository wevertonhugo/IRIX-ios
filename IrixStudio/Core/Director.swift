import Foundation

/// Porte de nexora/director.py: o Diretor Criativo transforma análise + pedido em um plano explicado.
enum Director {
    static func fmtTime(_ t: Double) -> String { String(format: "%02d:%05.2f", Int(t / 60), t.truncatingRemainder(dividingBy: 60)) }

    static func containsPhrase(_ text: String, _ phrase: String) -> Bool {
        let a = TextUtil.norm(text), b = TextUtil.norm(phrase)
        guard !b.isEmpty else { return false }
        if a.contains(b) { return true }
        return Double(SeqMatch.longestMatch(a, b)) >= 0.8 * Double(b.count)
    }

    static let contStart: Set<String> = TextUtil.anaphoricStart.union(["é", "foi", "que", "pois", "ou", "nem", "senão", "porém"])

    static func dependencies(_ an: Analysis) -> [Int: Int] {
        let valid = an.sentences.filter { !$0.has("false_start") && !$0.has("retake") }
        let dramaticStarts = Set(an.pauses.filter { $0.kind == "dramatic" }.map { ($0.end * 1000).rounded() })
        var deps: [Int: Int] = [:]
        for (a, b) in zip(valid, valid.dropFirst()) {
            let first = TextUtil.tokens(b.text).first ?? ""
            let suspended = TextUtil.endsWithAny(a.text.trimmingCharacters(in: .whitespaces), [",", "...", "…", ":"])
            if contStart.contains(first) || suspended || dramaticStarts.contains((b.start * 1000).rounded()) { deps[b.id] = a.id }
        }
        return deps
    }

    /// "errei", "desculpa", "peraí", "de novo"… em qualquer ponto da fala: sinal de que a tentativa deu errado
    static let errRegex = try! NSRegularExpression(pattern: #"\b(errei|errou|erro meu|desculpa|desculpe|perdao|perdão|pera[ií]?|espera a[ií]|calma a[ií]|opa|ops|de novo|denovo|recome[cç]ar|recome[cç]ando|n[aã]o,? n[aã]o)\b"#, options: [.caseInsensitive])
    static func hasErrMarker(_ text: String) -> Bool {
        let t = TextUtil.norm(text)
        return errRegex.firstMatch(in: t, range: NSRange(t.startIndex..., in: t)) != nil
    }

    /// nota de uma tentativa: completa, fluida (sem "ãh", sem travadas) e com boa imagem; a mais recente ganha no empate
    static func takeScore(_ tr: Transcript, _ s: Sentence, maxWords: Int, order: Int, vision: VisionData?) -> Double {
        let idx = s.wordIdx
        var gaps = 0
        for (x, y) in zip(idx, idx.dropFirst()) where tr.words[y].start - tr.words[x].end > 0.6 { gaps += 1 }
        var sc = 0.6 * min(1, Double(idx.count) / Double(max(1, maxWords)))
        sc -= 0.07 * Double(s.fillerWordIdx.count) + 0.08 * Double(gaps)
        if s.has("false_start") { sc -= 0.3 }
        if hasErrMarker(s.text) { sc -= 0.4 }                 // tentativa em que você disse "errei", "de novo"…
        if let vision { sc += 0.25 * vision.takeQuality(s.start, s.end).score }
        // quem erra repete até acertar: a tentativa mais recente ganha mais peso
        return sc + 0.1 * Double(order)
    }

    /// "escolha a melhor parte quando eu errar": junta todas as tentativas da mesma fala (parecidas, não só idênticas,
    /// inclusive quando uma ficou pela metade) e fica só com a melhor
    static func strictRetakes(_ tr: Transcript, _ an: Analysis, vision: VisionData?) -> ([Int: String], Set<Int>) {
        var out: [Int: String] = [:]
        var bests = Set<Int>()
        let S = an.sentences
        func words(_ t: String) -> [String] { TextUtil.norm(t).split(separator: " ").map(String.init) }
        func content(_ t: String) -> Set<String> { Set(words(t).filter { !TextUtil.stopwords.contains($0) && $0.count > 2 }) }
        /// palavras de conteúdo de x que aparecem em y, aceitando parecidas ("supermercado" x "mercado", "fiz" x "fizemos")
        func fuzzyCover(_ x: Set<String>, _ y: Set<String>) -> Double {
            guard !x.isEmpty else { return 0 }
            let hit = x.filter { w in y.contains(w) || y.contains { v in fuzzyWord(w, v) } }
            return Double(hit.count) / Double(x.count)
        }
        func similar(_ a: Sentence, _ b: Sentence, errBetween: Bool = false) -> (Bool, Double) {
            let wa = words(a.text), wb = words(b.text)
            guard wa.count >= 2, wb.count >= 2 else { return (false, 0) }
            let ratio = SeqMatch.ratio(wa.joined(separator: " "), wb.joined(separator: " "))
            let ca = content(a.text), cb = content(b.text)
            let small = min(ca.count, cb.count)
            let cover = small == 0 ? 0 : Double(ca.intersection(cb).count) / Double(small)
            let open = min(3, min(wa.count, wb.count))
            let sameOpen = open >= 2 && Array(wa.prefix(open)) == Array(wb.prefix(open))
            // a menor tentativa está contida na maior (parou no meio e recomeçou)?
            let (sh, lg) = wa.count <= wb.count ? (wa, wb) : (wb, wa)
            let contained = Double(SeqTokens.blocks(sh, lg).reduce(0) { $0 + $1.size }) / Double(sh.count)
            var ok = ratio >= 0.7 || (sameOpen && (ratio >= 0.45 || contained >= 0.7)) || (cover >= 0.8 && small >= 2 && ratio >= 0.5) || (contained >= 0.85 && sh.count >= 3)
            // frases parecidas mas com assunto diferente ("não é sobre dinheiro" / "não é sobre fama") não são regravação;
            // mas errar uma palavra ("supermercado" → "mercado") ou parar no meio continua sendo a mesma fala
            let (cs, cl) = ca.count <= cb.count ? (ca, cb) : (cb, ca)
            let fcover = fuzzyCover(cs, cl)
            if small > 0 && cover < 0.6 && fcover < 0.6 && !(errBetween && (sameOpen || ratio >= 0.45)) { ok = false }
            if small > 0 && fcover >= 0.6 && (sameOpen || ratio >= 0.55) { ok = true }
            // você avisou que errou ("errei", "de novo") e recomeçou parecido
            if errBetween && (sameOpen || ratio >= 0.45 || fcover >= 0.5 || contained >= 0.6) { ok = true }
            return (ok, ratio)
        }
        var used = Set<Int>()
        for (i, a) in S.enumerated() where !used.contains(a.id) {
            var group = [a]
            var simMax = 0.0
            var errSeen = hasErrMarker(a.text) || a.has("false_start")
            for b in S.dropFirst(i + 1).prefix(8) where !used.contains(b.id) {
                if b.start - a.end > 60 { break }
                // um "errei"/"de novo" sozinho entre as tentativas não é tentativa, mas avisa que a próxima é regravação
                if b.has("false_start") && TextUtil.norm(b.text).split(separator: " ").count <= 4 { errSeen = true; continue }
                let (ok, r) = similar(group.last!, b, errBetween: errSeen)
                let (ok2, r2) = similar(a, b, errBetween: errSeen)
                if hasErrMarker(b.text) { errSeen = true }
                if ok || ok2 { group.append(b); simMax = max(simMax, r, r2) }
            }
            guard group.count > 1 else { continue }
            let maxW = group.map(\.wordIdx.count).max() ?? 1
            let scored = group.enumerated().map { (k, s) in (s, takeScore(tr, s, maxWords: maxW, order: k, vision: vision)) }
            let best = scored.max { $0.1 < $1.1 }!.0
            for (s, sc) in scored where s.id != best.id {
                out[s.id] = String(format: "Gravação repetida: ficou a melhor tentativa (frase %d, a %@ de %d); esta teve nota %.2f", best.id,
                                   best.id == group.last!.id ? "última" : "\((group.firstIndex { $0.id == best.id } ?? 0) + 1)ª", group.count, sc)
            }
            for s in group { used.insert(s.id) }
            bests.insert(best.id)
            _ = simMax
        }
        return (out, bests)
    }

    /// recomeços dentro da mesma frase ("eu fui no... eu fui no mercado"): sai a tentativa interrompida
    /// palavras parecidas: erro de uma palavra por outra próxima ("supermercado"/"mercado", "fiz"/"fizemos")
    static func fuzzyWord(_ w: String, _ v: String) -> Bool {
        w == v || SeqMatch.ratio(w, v) >= 0.7 || (min(w.count, v.count) >= 4 && (w.hasPrefix(v) || v.hasPrefix(w) || w.hasSuffix(v) || v.hasSuffix(w)))
    }
    static func fuzzyFrac(_ xs: [String], _ ys: [String]) -> Double {
        xs.isEmpty ? 0 : Double(xs.filter { w in ys.contains { fuzzyWord(w, $0) } }.count) / Double(xs.count)
    }

    static func repeatedFrac(_ xs: [String], _ later: Set<String>) -> Double {
        xs.isEmpty ? 0 : Double(xs.filter { later.contains($0) }.count) / Double(xs.count)
    }

    static func restarts(_ tr: Transcript, protected: Set<Int>) -> [(Int, Int)] {
        let W = tr.words.map { TextUtil.stripAccents(TextUtil.norm($0.text)) }
        var out: [(Int, Int)] = []
        var i = 0
        while i < W.count - 2 {
            var hit: (Int, Int)? = nil
            var j = i + 1
            while j < W.count && tr.words[j].start - tr.words[i].start <= 18 && j - i <= 45 {
                var k = 0
                while j + k < W.count && i + k < j && W[i + k] == W[j + k] { k += 1 }
                let contentHits = (0..<k).filter { !TextUtil.stopwords.contains(W[i + $0]) && W[i + $0].count > 2 }.count
                let enough = k >= 3 || (k >= 2 && contentHits >= 1)
                if enough && W[i].count > 0 {
                    // recomeço x repetição de propósito ("não é sobre X. não é sobre Y."): a 1ª tentativa parou logo,
                    // ou o que ela dizia depois do começo comum é dito de novo na 2ª
                    let tail = Array(W[(i + k)..<j]).filter { !$0.isEmpty }
                    let later = Set(W[min(W.count, j + k)..<min(W.count, j + k + tail.count + 6)])
                    let tailContent = tail.filter { !TextUtil.stopwords.contains($0) && !TextUtil.fillersAlways.contains($0) && $0.count > 2 }
                    let repeated = !tailContent.isEmpty && Double(tailContent.filter { later.contains($0) }.count) / Double(tailContent.count) >= 0.7
                    let nextWord = j + k < W.count ? W[j + k] : ""
                    // a 1ª tentativa trocou uma palavra ("fui no supermercado… fui no mercado comprar") e a 2ª segue parecida
                    let tailStr = tail.joined(separator: " ")
                    let laterWords = Array(W[min(W.count, j + k)..<min(W.count, j + k + tail.count + 3)])
                    let laterStr = laterWords.joined(separator: " ")
                    let pause = tr.words[j].start - tr.words[j - 1].end
                    let fuzzyRedo = !tail.isEmpty && tail.count <= 10 && (SeqMatch.ratio(tailStr, laterStr) >= 0.6 || fuzzyFrac(tailContent, laterWords) >= 0.5 || (repeatedFrac(tailContent, later) >= 0.4 && pause >= 0.25))
                    let marker = hasErrMarker(tailStr) || hasErrMarker(W[max(i, j - 3)..<j].joined(separator: " "))
                    let aborted = tail.isEmpty || tail.allSatisfy { TextUtil.fillersAlways.contains($0) } || marker || fuzzyRedo
                        || (tail.count == 1 && tail[0].count >= 2 && nextWord.hasPrefix(tail[0]) && nextWord != tail[0])   // palavra cortada no meio
                    if aborted || repeated { hit = (i, j - 1) }
                    break
                }
                j += 1
            }
            if let h = hit, !(h.0...h.1).contains(where: { protected.contains($0) }) { out.append(h); i = h.1 + 1 } else { i += 1 }
        }
        return out
    }

    /// entre repetições completas, mantém o take anterior só quando a imagem dele é claramente melhor
    static func chooseTakes(_ an: Analysis, vision: VisionData?) -> [Int: (Int, String)] {
        guard let vision else { return [:] }
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        var swaps: [Int: (Int, String)] = [:]
        for a in an.sentences {
            guard let rep = a.tags.first(where: { $0.hasPrefix("replaced_by:") }), let bid = Int(rep.split(separator: ":")[1]), let b = S[bid] else { continue }
            if Double(TextUtil.norm(a.text).count) < 0.85 * Double(TextUtil.norm(b.text).count) { continue }
            let qa = vision.takeQuality(a.start, a.end), qb = vision.takeQuality(b.start, b.end)
            let fa = qa.score - 0.05 * Double(a.fillerWordIdx.count)
            let fb = qb.score - 0.05 * Double(b.fillerWordIdx.count)
            if fa - fb >= 0.08 {
                swaps[b.id] = (a.id, String(format: "Melhor take: frase %d tem imagem melhor (rosto %.0f%%, nitidez %.0f, centro %.2f) que a %d (rosto %.0f%%, nitidez %.0f, centro %.2f)",
                                            a.id, qa.rosto * 100, qa.nitidez, qa.centro, b.id, qb.rosto * 100, qb.nitidez, qb.centro))
            }
        }
        return swaps
    }

    static func buildPlan(_ tr: Transcript, _ an: Analysis, _ params: EditParams, vision: VisionData?) -> EditPlan {
        var st = Styles.resolve(params)
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        var dec: [Decision] = []
        var kept: [Int] = []
        var preserved = Set<Int>()
        let swaps = chooseTakes(an, vision: vision)
        let keptBySwap = Set(swaps.values.map(\.0))
        let whole = params.cutMode == "inteiro"
        // palavras e frases só saem se você marcar "remover vícios de linguagem"; sem isso, só as pausas são cortadas
        let clean = params.removeFillers == true || params.retakesStrict     // "escolher a melhor parte" também libera tirar as regravações
        // "escolher a melhor parte" vale também no modo "toda a fala fica" (só saem as tentativas repetidas/erradas)
        let retakesOn = params.retakesStrict && params.cutMode != "tudo"
        let (strict, bestTakes) = retakesOn ? strictRetakes(tr, an, vision: vision) : ([:], Set<Int>())

        for s in an.sentences {
            let pres = params.preservePhrases.contains { containsPhrase(s.text, $0) } || params.forceKeep.contains(s.id)
            if pres { preserved.insert(s.id) }
            if params.forceDrop.contains(s.id) {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Removida manualmente na timeline", ref: s.id))
            } else if !pres, let why = strict[s.id] {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: why, ref: s.id))
            } else if whole || !clean {
                kept.append(s.id)
            } else if !pres && s.has("false_start") {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Falso começo / comentário de gravação: \"\(s.text)\"", ref: s.id))
            } else if bestTakes.contains(s.id) {
                kept.append(s.id)                                   // a melhor tentativa do grupo fica, mesmo marcada como repetição
            } else if !pres, let sw = swaps[s.id] {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: sw.1 + "; mantida a frase \(sw.0)", ref: s.id))
            } else if keptBySwap.contains(s.id) {
                kept.append(s.id)
            } else if !pres && s.has("off_topic") && params.removeFillers == true && !params.preserveSpeech {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Fora do assunto principal", ref: s.id))
            } else if !pres && s.has("retake") {
                let rep = s.tags.first { $0.hasPrefix("replaced_by:") }?.split(separator: ":").last.map(String.init) ?? "?"
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Repetição: a fala é refeita na frase \(rep) (mantida a versão posterior)", ref: s.id))
            } else {
                kept.append(s.id)
            }
        }
        if kept.isEmpty { kept = an.sentences.map(\.id) }

        let deps = dependencies(an)
        let final = an.sentences.reversed().first { $0.has("final") && kept.contains($0.id) }?.id ?? kept.last!
        let finalSetup = an.sentences.filter { $0.has("final_setup") && kept.contains($0.id) }.map(\.id)

        // ---- gancho: o mais forte do ranking (ou o escolhido por você)
        let ranking = an.hooks.filter { kept.contains($0.sid) && $0.sid != final }
        var hook = an.sentences.first { $0.has("hook") && kept.contains($0.id) }?.id ?? kept[0]
        var hookWhy = "heurística"
        if let hs = params.hookSid, kept.contains(hs) {
            hook = hs; hookWhy = "escolhido por você"
        } else if let top = ranking.first, top.score >= 0.3 {
            hook = top.sid; hookWhy = top.reasons.prefix(4).joined(separator: ", ")
        }
        var mode = params.hookMode
        if params.coldOpen == "on" { mode = "move" } else if params.coldOpen == "off" { mode = "off" }

        var order = kept
        var teaserSid: Int? = nil
        if mode == "move" && hook != order[0] {
            let firstTok = TextUtil.tokens(S[hook]!.text).first ?? ""
            if !TextUtil.anaphoricStart.contains(firstTok) {
                order.removeAll { $0 == hook }; order.insert(hook, at: 0)
                dec.append(Decision(action: "cold_open", start: S[hook]!.start, end: S[hook]!.end, reason: "Gancho movido para o início (\(hookWhy))", ref: hook))
            }
        } else if mode == "teaser", params.hookSid == hook, let r = params.hookRange, r.count == 2, r[0] >= 0, r[1] < tr.words.count, hook != order[0] || tr.words[r[0]].start > S[hook]!.start + 0.3 {
            // trecho digitado por você: só ele abre o vídeo
            let len = tr.words[r[1]].end - tr.words[r[0]].start
            if len >= 0.4 && len <= 12 {
                teaserSid = hook
                dec.append(Decision(action: "teaser", start: tr.words[r[0]].start, end: tr.words[r[1]].end,
                                    reason: "Teaser: o trecho que você escolheu abre o vídeo (\"\(tr.words[r[0]...r[1]].map(\.text).joined(separator: " "))\")", ref: hook))
            } else {
                dec.append(Decision(action: "keep", start: tr.words[r[0]].start, end: tr.words[r[1]].end, reason: "Trecho escolhido para gancho longo demais (> 12 s): mantido no lugar", ref: hook))
            }
        } else if mode == "teaser" && hook != order[0] {
            let topScore = ranking.first?.score ?? 0
            let cands = [hook] + ranking.filter { $0.sid != hook && $0.score >= 0.8 * topScore }.map(\.sid)
            for sid in cands {
                let s = S[sid]!
                if sid != order[0] && s.end - s.start >= 1.0 && s.end - s.start <= 6.0 { teaserSid = sid; break }
            }
            if let t = teaserSid {
                hook = t
                dec.append(Decision(action: "teaser", start: S[hook]!.start, end: S[hook]!.end,
                                    reason: "Teaser: o gancho mais forte abre o vídeo (\(hookWhy)); depois o vídeo segue normal", ref: hook))
            } else {
                dec.append(Decision(action: "keep", start: S[hook]!.start, end: S[hook]!.end, reason: "Gancho longo demais para teaser (> 6 s): mantido no lugar", ref: hook))
            }
        }

        // recomeços no meio da frase
        if retakesOn {
            let prot = Set(an.sentences.filter { preserved.contains($0.id) }.flatMap(\.wordIdx))
            let keptSet = Set(order)
            let sidOfW = TimelineBuilder.wordSentenceMap(an)
            for (a, b) in restarts(tr, protected: prot) {
                guard let sid = sidOfW[a], keptSet.contains(sid) else { continue }
                let txt = tr.words[a...b].map(\.text).joined(separator: " ")
                for wi in a...b {
                    dec.append(Decision(action: "remove_range", start: tr.words[wi].start, end: tr.words[wi].end, reason: "Recomeço: tentativa interrompida \"\(txt)\" (ficou a que você completou)", ref: sidOfW[wi] ?? sid, wordIndex: wi))
                }
            }
        }

        // muletas: "ãh/hum" saem pelo estilo; "tipo/né/então" só se você pedir
        if st.removeFillers && !whole && params.removeFillers == true {
            for sid in order {
                for wi in S[sid]!.fillerWordIdx {
                    let w = tr.words[wi]
                    if !TextUtil.fillersAlways.contains(TextUtil.norm(w.text)) && params.removeFillers != true { continue }
                    dec.append(Decision(action: "remove_filler", start: w.start, end: w.end, reason: "Muleta de fala \"\(w.text)\" isolada por pausa/vírgula", ref: sid, wordIndex: wi))
                }
            }
        }
        for r in params.dropRanges where r.count == 2 {
            for sid in order {
                for wi in S[sid]!.wordIdx {
                    let w = tr.words[wi]
                    if w.start >= r[0] - 0.02 && w.end <= r[1] + 0.02 {
                        dec.append(Decision(action: "remove_range", start: w.start, end: w.end, reason: String(format: "Trecho %.1fs a %.1fs removido manualmente", r[0], r[1]), ref: sid, wordIndex: wi))
                    }
                }
            }
        }

        var highlights: [Int] = []
        if mode != "off" && teaserSid == nil && !order.isEmpty && hook == order[0] {
            highlights.append(hook)
            dec.append(Decision(action: "highlight", start: S[hook]!.start, end: S[hook]!.end, reason: "Gancho já é a abertura: destacado (\(hookWhy))", ref: hook))
        }
        if params.highlightFinal { highlights.append(final) }

        let removed = Set(dec.filter { $0.action == "remove_filler" || $0.action == "remove_range" }.compactMap(\.wordIndex))
        var teaserLen = teaserSid.map { S[$0]!.end - S[$0]!.start + 0.3 } ?? 0
        if teaserSid != nil, let r = params.hookRange, r.count == 2, r[1] < tr.words.count { teaserLen = tr.words[r[1]].end - tr.words[r[0]].start + 0.3 }
        func est() -> Double { TimelineBuilder.estimateDuration(TimelineBuilder.computeRanges(tr, an, order, removed, st, params)) + teaserLen }
        var duration = est()

        if let target = params.targetDuration, duration > target * 1.03, !whole {
            if st.gap > 0.06 || st.dramaticMax > 0.5 {
                st.gap = min(st.gap, 0.06)
                if !params.keepPauseBeforeFinal { st.dramaticMax = min(st.dramaticMax, 0.5) }
                dec.append(Decision(action: "trim_pause", start: 0, end: 0, reason: String(format: "Duração alvo %.0fs: pausas encurtadas para caber", target)))
                duration = est()
            }
            var protected = Set([hook, final]).union(finalSetup).union(preserved).union(highlights)
            if let t = teaserSid { protected.insert(t) }
            protected.formUnion(an.sentences.filter { $0.has("list_item") }.map(\.id))
            var changed = true
            while changed {
                changed = false
                for (j, i) in deps where protected.contains(j) && !protected.contains(i) { protected.insert(i); changed = true }
            }
            if !params.allowDropForDuration && duration > target * 1.03 {
                dec.append(Decision(action: "note", start: 0, end: 0, reason: String(format: "Duração alvo %.0fs: a fala foi preservada inteira (%.0fs). Para encurtar mais, peça \"pode cortar frases\" ou corte na timeline.", target, duration)))
            }
            while params.allowDropForDuration && duration > target * 1.03 && order.count > 2 {
                let cands = order.filter { !protected.contains($0) }
                if cands.isEmpty { break }
                func group(_ sid: Int) -> [Int] {
                    var g = [sid]
                    for (j, i) in deps.sorted(by: { $0.key < $1.key }) where g.contains(i) && order.contains(j) && !protected.contains(j) { g.append(j) }
                    return g
                }
                let victim = cands.min { a, b in
                    let ga = group(a), gb = group(b)
                    return ga.map { S[$0]!.score }.reduce(0, +) / Double(ga.count) < gb.map { S[$0]!.score }.reduce(0, +) / Double(gb.count)
                }!
                for v in group(victim) {
                    order.removeAll { $0 == v }; kept.removeAll { $0 == v }
                    dec.append(Decision(action: "drop", start: S[v]!.start, end: S[v]!.end,
                                        reason: String(format: "Duração alvo %.0fs: trecho de menor impacto (%.2f) removido", target, S[v]!.score) + (v != victim ? " junto com a frase da qual depende" : "") + ": \"\(S[v]!.text)\"", ref: v))
                }
                duration = est()
            }
        }

        for sid in order {
            let s = S[sid]!
            var why: [String] = []
            if sid == hook { why.append("gancho/abertura") }
            if sid == final { why.append("conclusão") }
            if preserved.contains(sid) { why.append("frase preservada a pedido") }
            if highlights.contains(sid) { why.append("destaque") }
            dec.append(Decision(action: "keep", start: s.start, end: s.end, reason: "Mantida" + (why.isEmpty ? "" : " (\(why.joined(separator: ", ")))"), ref: sid))
            if highlights.contains(sid) { dec.append(Decision(action: "highlight", start: s.start, end: s.end, reason: "Legenda em destaque e reenquadramento", ref: sid)) }
        }
        for p in an.pauses {
            if p.kind == "dramatic" {
                dec.append(Decision(action: "keep_pause", start: p.start, end: p.end, reason: String(format: "Pausa dramática de %.2fs preservada (máx. %.2fs)", p.duration, st.dramaticMax)))
            } else if p.duration >= 0.4 && p.duration > st.gap + 0.1 {
                dec.append(Decision(action: "trim_pause", start: p.start, end: p.end, reason: String(format: "Pausa de %.2fs reduzida para ~%.2fs", p.duration, st.gap)))
            }
        }

        let concl = order.filter { finalSetup.contains($0) || $0 == final }
        let structure: [String: [Int]] = ["abertura": order.isEmpty ? [] : [order[0]],
                                          "desenvolvimento": order.dropFirst().filter { !concl.contains($0) },
                                          "conclusao": concl]
        let nDrop = dec.filter { $0.action == "drop" }.count
        let nFill = dec.filter { $0.action == "remove_filler" }.count
        let nDram = dec.filter { $0.action == "keep_pause" }.count
        var summary = "Tema: \(an.topic.isEmpty ? "n/d" : an.topic). Mensagem principal: \"\(an.mainMessage)\". Estilo \(params.style) (\(st.name)). \(order.count) de \(an.sentences.count) frases mantidas, \(nDrop) removidas, \(nFill) muletas cortadas, \(nDram) pausa(s) dramática(s) preservada(s). Abertura: \"\(S[order[0]]!.text)\" | Final: \"\(S[final]!.text)\". " + String(format: "Duração estimada: %.1fs", duration) + (params.targetDuration.map { String(format: " (alvo %.0fs).", $0) } ?? ".")
        if let t = teaserSid { summary = "Teaser de abertura: \"\(S[t]!.text)\". " + summary }
        dec.sort { ($0.start, $0.action) < ($1.start, $1.action) }
        return EditPlan(params: params, decisions: dec, keptSentenceIds: kept, order: order, hookId: hook, highlightIds: highlights,
                        structure: structure, summary: summary, style: st, teaserSid: teaserSid, estimatedDuration: (duration * 100).rounded() / 100)
    }
}
