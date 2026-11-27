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

    /// "escolha a melhor parte quando eu errar": regravações parecidas, não só idênticas
    static func strictRetakes(_ an: Analysis, vision: VisionData?) -> [Int: String] {
        var out: [Int: String] = [:]
        let S = an.sentences.filter { !$0.has("false_start") }
        for (i, a) in S.enumerated() {
            if out[a.id] != nil { continue }
            let wa = TextUtil.norm(a.text).split(separator: " ").map(String.init)
            if wa.count < 3 { continue }
            for b in S.dropFirst(i + 1).prefix(3) {
                if out[b.id] != nil { continue }
                let wb = TextUtil.norm(b.text).split(separator: " ").map(String.init)
                let ratio = SeqMatch.ratio(wa.joined(separator: " "), wb.joined(separator: " "))
                let sameOpen = wb.count >= 3 && Array(wa.prefix(3)) == Array(wb.prefix(3)) && ratio >= 0.5
                if (ratio < 0.72 && !sameOpen) || !TextUtil.sameContent(a.text, b.text) { continue }
                var drop = a, keep = b
                if let vision, ratio >= 0.6, Double(wa.count) >= Double(wb.count) * 0.9 {
                    let qa = vision.takeQuality(a.start, a.end), qb = vision.takeQuality(b.start, b.end)
                    if qa.score > qb.score + 0.15 { drop = b; keep = a }
                }
                out[drop.id] = "Gravação repetida: escolhida a melhor tentativa (frase \(keep.id)); semelhança \(Int((ratio * 100).rounded()))%"
                break
            }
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
        let strict = params.retakesStrict ? strictRetakes(an, vision: vision) : [:]

        for s in an.sentences {
            let pres = params.preservePhrases.contains { containsPhrase(s.text, $0) } || params.forceKeep.contains(s.id)
            if pres { preserved.insert(s.id) }
            if params.forceDrop.contains(s.id) {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Removida manualmente na timeline", ref: s.id))
            } else if !pres && s.has("false_start") {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: "Falso começo / comentário de gravação: \"\(s.text)\"", ref: s.id))
            } else if !pres, let sw = swaps[s.id] {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: sw.1 + "; mantida a frase \(sw.0)", ref: s.id))
            } else if !pres, let why = strict[s.id] {
                dec.append(Decision(action: "drop", start: s.start, end: s.end, reason: why, ref: s.id))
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

        // muletas: "ãh/hum" saem pelo estilo; "tipo/né/então" só se você pedir
        if st.removeFillers {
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
        let teaserLen = teaserSid.map { S[$0]!.end - S[$0]!.start + 0.3 } ?? 0
        func est() -> Double { TimelineBuilder.estimateDuration(TimelineBuilder.computeRanges(tr, an, order, removed, st, params)) + teaserLen }
        var duration = est()

        if let target = params.targetDuration, duration > target * 1.03 {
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
