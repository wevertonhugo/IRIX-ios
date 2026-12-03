import Foundation

// MARK: B-roll por comando: você pede em palavras e a IA mexe em um, vários ou todos

extension BrollSource {
    /// busca sem conteúdo sexual explícito: termos assim viram uma busca neutra de saúde e educação
    func safeSearch(_ query: String, lang: String) async throws -> [BrollCandidate] {
        let q = BrollSafety.clean(query)
        return try await search(q, lang: lang).filter { !BrollSafety.unsafe($0.tags) }
    }
}

enum BrollSafety {
    static let bad = #"\b(sex|sexual|sexy|intercourse|nude|nudity|naked|porn\w*|erotic\w*|lingerie|bikini|kiss\w*|bed ?room couple|sexo|transa\w*|nu[ae]?s?|pelad\w*|er[oó]tic\w*|beij\w*)\b"#
    static func unsafe(_ s: String) -> Bool { s.lowercased().range(of: bad, options: .regularExpression) != nil }
    static func clean(_ q: String) -> String { unsafe(q) ? "health education prevention" : q }
}

struct BrollCommandResult { var label: String; var message: String; var apply: (inout EditParams) -> Void }

enum BrollAI {
    /// interpreta o pedido e devolve a mudança nos parâmetros (aplicada numa nova edição)
    static func interpret(_ text: String, tl: Timeline, sentences: [Sentence], llm: LLMClient?) async -> BrollCommandResult? {
        let items = tl.broll.enumerated().filter { $0.element.react == nil }
        if let llm, let r = try? await withAI(text, items: items, tl: tl, sentences: sentences, llm: llm) { return r }
        return rules(text, items: items, tl: tl)
    }

    static func srcT(_ b: BrollItem, _ tl: Timeline) -> Double? { b.srcT ?? tl.outToSrc(b.outStart + 0.01).map { ($0 * 1000).rounded() / 1000 } }

    static func remove(_ b: BrollItem, _ tl: Timeline, _ p: inout EditParams) {
        if b.manual {
            if let st = b.srcT { p.manualBroll.removeAll { abs($0.srcT - st) <= 0.05 } }
            p.extraMedia.removeAll { $0 == b.page || $0 == b.file }
        } else if let sid = b.sentenceId, !p.brollSkip.contains(sid) { p.brollSkip.append(sid) }
    }

    static func replace(_ b: BrollItem, query: String, _ tl: Timeline, _ p: inout EditParams) {
        guard let st = srcT(b, tl) else { return }
        remove(b, tl, &p)
        p.manualBroll.removeAll { abs($0.srcT - st) <= 0.05 }
        p.manualBroll.append(ManualBroll(query: BrollSafety.clean(query), srcT: st, dur: max(0.8, b.outEnd - b.outStart)))
        if p.broll == "off" { p.broll = "on" }
    }

    static func withAI(_ text: String, items: [(offset: Int, element: BrollItem)], tl: Timeline, sentences: [Sentence], llm: LLMClient) async throws -> BrollCommandResult? {
        let list = items.map { k, b -> String in
            let said = sentences.first { $0.id == b.sentenceId }?.text ?? ""
            let what = b.kind == "word" ? "texto na tela \"\(b.text ?? b.query)\"" : b.kind == "versus" ? "comparação \(b.text ?? "")" : "\(b.kind == "image" ? "foto" : "vídeo") buscado por \"\(b.query)\""
            return String(format: "%d: %.1f–%.1fs · %@ · %@%@", k, b.outStart, b.outEnd, what, b.manual ? "seu · " : "", said.isEmpty ? "" : "fala: \"\(said)\"")
        }.joined(separator: "\n")
        let sys = """
        Você ajusta o B-roll (imagens e vídeos de apoio) de um Reels. Recebe a lista atual e um pedido em português. Responda só com JSON:
        {"acoes":[{"tipo":"trocar","itens":[0,3],"buscas":["busca em inglês para o item 0","busca para o item 3"]},
                  {"tipo":"remover","itens":[5]},
                  {"tipo":"inserir","tempo":12.5,"busca":"busca em inglês","duracao":3}],
         "geral":{"quantidade":0,"layout":"","ritmo":"","textos":null,"desligar":false,"novas":false},
         "resumo":"o que você fez, em uma frase curta em português"}
        Regras: "itens" usa os números da lista; "todos" vira a lista com todos os números. Em "trocar", uma busca por item, curta (2 a 4 palavras), em inglês, de banco de vídeos, concreta e visual, variada entre os itens, combinando com a fala e com o pedido.
        Nada sexual, nu, sensual ou violento: em assuntos de saúde sexual, use imagens educativas (consultório, médico conversando, exame de sangue, preservativo na embalagem, fita vermelha).
        "geral": quantidade -1 (menos imagens), 0 ou 1 (mais); layout "full" (tela toda) ou "topo" (faixa em cima, você aparece); ritmo "frase" ou "palavra"; textos true/false liga ou desliga os textos na tela (Aa); desligar true tira todo o B-roll; novas true sorteia imagens novas para tudo. Deixe vazio/null o que não foi pedido.
        """
        let out = try await llm.completeJSON(system: sys, user: "Lista atual:\n\(list.isEmpty ? "(sem B-roll)" : list)\n\nPedido: \(text)")
        let acts = (out["acoes"] as? [[String: Any]]) ?? []
        let g = (out["geral"] as? [String: Any]) ?? [:]
        let resumo = (out["resumo"] as? String) ?? text
        func idxs(_ v: Any?) -> [Int] {
            if let s = v as? String, s.lowercased().contains("todos") { return items.map(\.offset) }
            return ((v as? [Any]) ?? []).compactMap { ($0 as? Int) ?? Int("\($0)") }.filter { k in items.contains { $0.offset == k } }
        }
        var ops: [(inout EditParams) -> Void] = []
        var count = 0
        for a in acts {
            let tipo = ((a["tipo"] as? String) ?? "").lowercased()
            if tipo == "trocar" {
                let ks = idxs(a["itens"]), qs = (a["buscas"] as? [String]) ?? []
                let one = (a["busca"] as? String) ?? qs.first ?? ""
                for (n, k) in ks.enumerated() {
                    let q = n < qs.count ? qs[n] : one
                    guard !q.trimmingCharacters(in: .whitespaces).isEmpty else { continue }
                    let b = tl.broll[k]
                    ops.append { BrollAI.replace(b, query: q, tl, &$0) }; count += 1
                }
            } else if tipo == "remover" {
                for k in idxs(a["itens"]) { let b = tl.broll[k]; ops.append { BrollAI.remove(b, tl, &$0) }; count += 1 }
            } else if tipo == "inserir", let q = a["busca"] as? String, !q.isEmpty {
                let t = (a["tempo"] as? Double) ?? Double("\(a["tempo"] ?? "")") ?? 0
                let d = (a["duracao"] as? Double) ?? 3
                if let st = tl.outToSrc(min(max(0.1, t), tl.duration - 0.5)) {
                    ops.append { $0.manualBroll.append(ManualBroll(query: BrollSafety.clean(q), srcT: (st * 1000).rounded() / 1000, dur: max(1, min(8, d)))); if $0.broll == "off" { $0.broll = "on" } }
                    count += 1
                }
            }
        }
        if let q = (g["quantidade"] as? Int) ?? Int("\(g["quantidade"] ?? "")"), q != 0 { ops.append { $0.brollAmount = max(-1, min(1, q)); if $0.broll == "off" { $0.broll = "on" } }; count += 1 }
        if let l = g["layout"] as? String, ["full", "topo"].contains(l) { ops.append { $0.brollLayout = l }; count += 1 }
        if let r = g["ritmo"] as? String, ["frase", "palavra"].contains(r) { ops.append { $0.brollRhythm = r }; count += 1 }
        if let w = g["textos"] as? Bool { ops.append { $0.brollCards = w; if !w { $0.brollRhythm = "frase" } }; count += 1 }
        if (g["novas"] as? Bool) == true { ops.append { $0.brollSeed += 1; if $0.broll == "off" { $0.broll = "on" } }; count += 1 }
        if (g["desligar"] as? Bool) == true { ops = [{ $0.broll = "off" }]; count = 1 }
        guard count > 0 else { return nil }
        let all = ops
        return BrollCommandResult(label: "B-roll: \(resumo)", message: resumo) { p in for o in all { o(&p) } }
    }

    /// sem IA: os pedidos mais comuns
    static func rules(_ text: String, items: [(offset: Int, element: BrollItem)], tl: Timeline) -> BrollCommandResult? {
        let t = TextUtil.stripAccents(text.lowercased())
        if t.range(of: #"sem b-?roll|tir\w* (todo|tudo)|remov\w* (todo|tudo)"#, options: .regularExpression) != nil {
            return .init(label: "sem B-roll", message: "Tirei todo o B-roll.") { $0.broll = "off" }
        }
        if t.range(of: #"(sem|tir\w*|remov\w*) (os )?(textos?|palavras?|letras?|aa\b)"#, options: .regularExpression) != nil {
            return .init(label: "B-roll sem textos na tela", message: "Tirei os textos na tela.") { $0.brollCards = false; $0.brollRhythm = "frase" }
        }
        if t.range(of: #"mais (imagens|b-?roll)"#, options: .regularExpression) != nil { return .init(label: "mais B-roll", message: "Mais imagens.") { $0.brollAmount = 1; $0.broll = "on" } }
        if t.range(of: #"menos (imagens|b-?roll)"#, options: .regularExpression) != nil { return .init(label: "menos B-roll", message: "Menos imagens.") { $0.brollAmount = -1 } }
        if let r = t.range(of: #"(troc|mud|substitu)\w* (todos|tudo|todas)[^,]* (por|para|com) "#, options: .regularExpression) {
            let q = String(text[text.index(text.startIndex, offsetBy: t.distance(from: t.startIndex, to: r.upperBound))...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !q.isEmpty else { return nil }
            let bs = items.map(\.element).filter { $0.kind != "word" }
            return .init(label: "B-roll: todos por \"\(q)\"", message: "Troquei todos por \"\(q)\".") { p in for b in bs { BrollAI.replace(b, query: q, tl, &p) } }
        }
        if t.range(of: #"(troc|nov)\w* (as )?(imagens|b-?roll)"#, options: .regularExpression) != nil {
            return .init(label: "trocar as imagens de B-roll", message: "Sorteei imagens novas.") { $0.broll = "on"; $0.brollSeed += 1 }
        }
        return nil
    }
}
