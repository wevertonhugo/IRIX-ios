import Foundation

/// Texto da publicação: título do gancho, resumo, chamada para ação, hashtags e créditos das imagens e da trilha.
enum PostText {
    static func hashtags(_ an: Analysis, _ tr: Transcript) -> [String] {
        var tags: [String] = []
        func add(_ w: String) {
            let t = TextUtil.stripAccents(TextUtil.norm(w)).replacingOccurrences(of: " ", with: "").filter { $0.isLetter || $0.isNumber }
            if t.count >= 4, !tags.contains(t) { tags.append(t) }
        }
        if !an.topic.isEmpty { add(an.topic) }
        for k in an.keywords.prefix(8) { add(k) }
        return tags.prefix(8).map { "#" + $0 } + ["#reels"]
    }

    static func credits(_ v: VersionInfo) -> String {
        var c = Broll.creditsText(v.timeline).trimmingCharacters(in: .whitespacesAndNewlines)
        if v.params.music, !v.params.musicCredit.isEmpty { c += (c.isEmpty ? "" : "\n") + v.params.musicCredit }
        return c
    }

    static func heuristic(_ tr: Transcript, _ an: Analysis, _ v: VersionInfo) -> String {
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        var title = v.timeline.title?.text ?? ""
        if title.isEmpty, let h = v.plan.hookId, let s = S[h] { title = HookTitle.headline(s.text) }
        if title.isEmpty, let f = v.plan.order.first, let s = S[f] { title = HookTitle.headline(s.text) }
        var body = an.mainMessage.trimmingCharacters(in: .whitespaces)
        if body.isEmpty { body = v.plan.order.prefix(3).compactMap { S[$0]?.text }.joined(separator: " ") }
        if body.count > 240 { body = String(body.prefix(237)) + "…" }
        let lastTxt = v.plan.order.last.flatMap { S[$0]?.text } ?? ""
        let cta = ["comenta", "segue", "salva", "compartilha", "manda"].contains { lastTxt.lowercased().contains($0) }
            ? lastTxt : "Salva esse vídeo e manda pra quem precisa ver isso 👇"
        var parts = [title.capitalized(with: Locale(identifier: "pt_BR")), body, cta, hashtags(an, tr).joined(separator: " ")]
        let cr = credits(v)
        if !cr.isEmpty { parts.append("Créditos:\n" + cr) }
        return parts.filter { !$0.isEmpty }.joined(separator: "\n\n")
    }

    static func withLLM(_ tr: Transcript, _ an: Analysis, _ v: VersionInfo, llm: LLMClient) async throws -> String {
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let fala = v.plan.order.compactMap { S[$0]?.text }.joined(separator: " ")
        let sys = "Você escreve a legenda de um post de Reels em português do Brasil, a partir da fala do vídeo. Formato: uma primeira linha forte (gancho), 2 a 4 frases curtas com a ideia principal, uma chamada para ação e de 5 a 8 hashtags relevantes. Tom natural, sem exageros e sem inventar fatos que não estão na fala. Responda {\"legenda\": \"...\"}."
        let out = try await llm.completeJSON(system: sys, user: String(fala.prefix(4000)))
        guard var text = out["legenda"] as? String, !text.isEmpty else { throw IrixError.export("a IA não devolveu a legenda") }
        let cr = credits(v)
        if !cr.isEmpty { text += "\n\nCréditos:\n" + cr }
        return text
    }
}
