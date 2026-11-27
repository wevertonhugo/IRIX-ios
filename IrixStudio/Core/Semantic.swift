import Foundation

/// Porte de nexora/analysis/semantic.py
enum Semantic {
    static let sentGap = 0.70

    static func segmentSentences(_ tr: Transcript) -> [Sentence] {
        let W = tr.words
        var groups: [[Int]] = []
        var cur: [Int] = []
        for (i, w) in W.enumerated() {
            cur.append(i)
            let endsPunct = TextUtil.matches(#"[.?!…]$"#, w.text)
            let gap = i + 1 < W.count ? W[i + 1].start - w.end : 99
            if endsPunct || gap >= sentGap { groups.append(cur); cur = [] }
        }
        if !cur.isEmpty { groups.append(cur) }
        return groups.enumerated().map { k, idx in
            Sentence(id: k, text: idx.map { W[$0].text }.joined(separator: " "), start: W[idx[0]].start, end: W[idx.last!].end, wordIdx: idx)
        }
    }

    static func detectFillers(_ tr: Transcript, _ s: Sentence) -> [Int] {
        let W = tr.words
        var res: [Int] = []
        for (pos, i) in s.wordIdx.enumerated() {
            let t = TextUtil.norm(W[i].text)
            if TextUtil.fillersAlways.contains(t) { res.append(i); continue }
            if TextUtil.fillersConditional.contains(t) {
                let prevComma = pos > 0 && W[s.wordIdx[pos - 1]].text.hasSuffix(",")
                let ownComma = W[i].text.hasSuffix(",") || W[i].text.hasSuffix("...")
                let gapAfter = i + 1 < W.count ? W[i + 1].start - W[i].end : 0
                let gapBefore = i > 0 ? W[i].start - W[i - 1].end : 0
                let next = i + 1 < W.count ? TextUtil.norm(W[i + 1].text) : ""
                let isolated = gapBefore >= 0.15 && gapAfter >= 0.12 && !["de", "do", "da", "que", "assim"].contains(next)
                if (prevComma && ownComma) || (ownComma && pos == 0) || (prevComma && gapAfter > 0.25) || isolated {
                    if s.wordIdx.count > 3 { res.append(i) }
                }
            }
        }
        return res
    }

    static func scoreSentence(_ s: Sentence, position: Double) -> Double {
        let toks = TextUtil.tokens(s.text)
        guard !toks.isEmpty else { return 0 }
        var sc = 0.15
        if s.text.trimmingCharacters(in: .whitespaces).hasSuffix("?") { sc += 0.25 }
        let low = toks.joined(separator: " ")
        if low.contains("você sabia") || low.contains("sabia que") || low.contains("imagina") { sc += 0.25 }
        if toks.contains(where: { TextUtil.isDigits($0) || TextUtil.numberWords.contains($0) }) { sc += 0.1 }
        sc += min(0.3, 0.08 * Double(toks.filter { TextUtil.strongWords.contains($0) }.count))
        if toks.contains("você") || toks.contains("seu") || toks.contains("sua") { sc += 0.08 }
        if (6...22).contains(toks.count) { sc += 0.07 }
        if position < 0.2 { sc += 0.05 }
        return (min(1, sc) * 1000).rounded() / 1000
    }

    static func analyze(_ tr: Transcript) -> (sentences: [Sentence], pauses: [Pause], keywords: [String], topic: String, main: String) {
        var sents = segmentSentences(tr)
        let n = sents.count
        let W = tr.words
        for k in sents.indices {
            sents[k].score = scoreSentence(sents[k], position: Double(k) / Double(max(1, n)))
            sents[k].fillerWordIdx = detectFillers(tr, sents[k])
            let low = TextUtil.norm(sents[k].text)
            let lowWords = low.split(separator: " ").count
            if TextUtil.metaPatterns.contains(where: { TextUtil.matches($0, low) }) && lowWords <= 7 {
                sents[k].tags.append("false_start")
            } else if sents[k].wordIdx.allSatisfy({ let t = TextUtil.norm(W[$0].text); return TextUtil.fillersAlways.contains(t) || TextUtil.fillersConditional.contains(t) }) {
                sents[k].tags.append("false_start")
            }
            if sents[k].text.trimmingCharacters(in: .whitespaces).hasSuffix("?") { sents[k].tags.append("question") }
            if TextUtil.dramaticCues.contains(where: { low.contains($0) }) { sents[k].tags.append("emphasis") }
            if TextUtil.matches(#"^(e )?(o |a )?(primeir|segund|terceir|quart|quint|últim|ultim)[oa]s? "#, low) ||
                TextUtil.matches(#"^(e )?(o |a )?(dica|passo|erro|hábito|regra|motivo) (n[úu]mero )?(1|2|3|4|5|um|dois|três|quatro|cinco)\b"#, low) {
                sents[k].tags.append("list_item")
            }
        }
        // repetições e regravações: a versão posterior costuma ser a boa
        for i in sents.indices {
            let na = TextUtil.norm(sents[i].text)
            if sents[i].has("false_start") || na.split(separator: " ").count < 2 { continue }
            for j in (i + 1)..<min(i + 4, sents.count) where j > i {
                let nb = TextUtil.norm(sents[j].text)
                let ratio = SeqMatch.ratio(na, nb)
                let prefix = na.split(separator: " ").count >= 3 && nb.hasPrefix(na) && nb.count > na.count
                if (ratio >= 0.85 || prefix) && TextUtil.sameContent(sents[i].text, sents[j].text) {
                    sents[i].tags.append("retake")
                    sents[i].tags.append("replaced_by:\(sents[j].id)")
                    break
                }
            }
        }
        // gancho e final
        let validIdx = sents.indices.filter { !sents[$0].has("false_start") && !sents[$0].has("retake") }
        if !validIdx.isEmpty {
            let head = Array(validIdx.prefix(max(3, validIdx.count / 3)))
            var best = head[0]
            for h in head where sents[h].score > sents[best].score { best = h }
            sents[best].tags.append("hook")
            sents[validIdx.last!].tags.append("final")
            if TextUtil.tokens(sents[validIdx.last!].text).count <= 4 && validIdx.count >= 2 {
                sents[validIdx[validIdx.count - 2]].tags.append("final_setup")
            }
        }
        let pauses = detectPauses(tr, sents)
        var counts: [String: Int] = [:]
        var firstSeen: [String: Int] = [:]
        var order = 0
        for i in validIdx {
            for t in TextUtil.contentTokens(sents[i].text) {
                counts[t, default: 0] += 1
                if firstSeen[t] == nil { firstSeen[t] = order; order += 1 }
            }
        }
        let keywords = counts.keys.sorted { (counts[$0]!, -firstSeen[$0]!) > (counts[$1]!, -firstSeen[$1]!) }.prefix(6).map { $0 }
        var main = ""
        if !validIdx.isEmpty {
            let top3 = Set(keywords.prefix(3))
            let best = validIdx.max { a, b in
                let sa = sents[a].score + 0.05 * Double(TextUtil.contentTokens(sents[a].text).filter { top3.contains($0) }.count)
                let sb = sents[b].score + 0.05 * Double(TextUtil.contentTokens(sents[b].text).filter { top3.contains($0) }.count)
                return sa < sb
            }!
            main = sents[best].text
        }
        return (sents, pauses, Array(keywords), keywords.prefix(3).joined(separator: ", "), main)
    }

    static func detectPauses(_ tr: Transcript, _ sents: [Sentence]) -> [Pause] {
        let W = tr.words
        var sentOf: [Int: Int] = [:]
        for (k, s) in sents.enumerated() { for i in s.wordIdx { sentOf[i] = k } }
        let finalIds = Set(sents.filter { $0.has("final") }.map(\.id))
        var out: [Pause] = []
        guard W.count > 1 else { return out }
        for i in 0..<(W.count - 1) {
            let gap = W[i + 1].start - W[i].end
            if gap < 0.15 { continue }
            var kind = gap < 0.45 ? "breath" : "silence"
            let prevTxt = TextUtil.norm(W[max(0, i - 8)...i].map(\.text).joined(separator: " "))
            let cue = TextUtil.dramaticCues.contains { prevTxt.contains($0) }
            let suspended = TextUtil.endsWithAny(W[i].text, [",", "...", "…", ":"]) || !TextUtil.matches(#"[.?!]$"#, W[i].text)
            let nxt = sentOf[i + 1].map { sents[$0] }
            let newSentence = nxt != nil && nxt!.wordIdx[0] == i + 1
            let beforeFinal = newSentence && finalIds.contains(nxt!.id)
            let punchline = beforeFinal && nxt!.wordIdx.count <= 4
            if gap >= 0.40 && gap <= 2.5 && ((cue && (suspended || newSentence)) || (beforeFinal && suspended) || punchline) {
                kind = "dramatic"
            }
            out.append(Pause(start: W[i].end, end: W[i + 1].start, kind: kind))
        }
        return out
    }
}
