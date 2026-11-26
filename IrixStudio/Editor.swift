import Foundation

/// Decide o que fica no vídeo. Regra do IRIX: tudo o que foi falado fica;
/// só saem regravações (a mesma fala repetida), hesitações ("ãh", "hum") e pausas longas.
enum Editor {
    static let hesitations: Set<String> = ["ah", "ahn", "ahm", "eh", "ehm", "hum", "hm", "hmm", "uhm", "uh", "um", "aham"]

    static func normalize(_ s: String) -> [String] {
        let folded = s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "pt_BR"))
        let cleaned = folded.unicodeScalars.map { CharacterSet.alphanumerics.contains($0) ? Character($0) : " " }
        return String(cleaned).split(separator: " ").map(String.init)
    }

    static func sentences(_ words: [Word]) -> [Sentence] {
        var out: [Sentence] = []
        var cur: [Word] = []
        for w in words {
            if let last = cur.last, w.start - last.end > 0.7 {
                out.append(Sentence(words: cur)); cur = []
            }
            cur.append(w)
            if let c = w.text.last, ".?!".contains(c) {
                out.append(Sentence(words: cur)); cur = []
            }
        }
        if !cur.isEmpty { out.append(Sentence(words: cur)) }
        return out
    }

    private static func lcs(_ a: [String], _ b: [String]) -> Int {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        var prev = [Int](repeating: 0, count: b.count + 1)
        for x in a {
            var row = [Int](repeating: 0, count: b.count + 1)
            for (j, y) in b.enumerated() {
                row[j + 1] = x == y ? prev[j] + 1 : max(prev[j + 1], row[j])
            }
            prev = row
        }
        return prev[b.count]
    }

    /// A frase anterior é uma tentativa descartada da posterior?
    static func isRetake(_ earlier: Sentence, of later: Sentence) -> Bool {
        let a = normalize(earlier.text).filter { !hesitations.contains($0) }
        let b = normalize(later.text).filter { !hesitations.contains($0) }
        guard a.count >= 2, b.count >= 2 else { return false }
        // começo interrompido: "parei de" ... "parei de fumar há dois anos"
        if a.count < b.count, Array(b.prefix(a.count)) == a { return true }
        // mesma fala repetida (≥ 75% igual, frases com 4+ palavras)
        let longest = max(a.count, b.count)
        guard longest >= 4 else { return a == b }
        return Double(lcs(a, b)) / Double(longest) >= 0.75
    }

    static func plan(words: [Word], audio: AudioAnalysis, options: EditOptions) -> (segments: [Segment], kept: [Word], report: EditReport) {
        var report = EditReport()
        report.originalDuration = audio.duration
        let total = audio.duration
        guard !words.isEmpty else {
            report.finalDuration = total
            return ([Segment(start: 0, end: total)], [], report)
        }

        // 1. regravações: compara cada frase com as duas seguintes e fica com a última tentativa
        var sents = sentences(words)
        if options.removeRetakes {
            var drop = Set<Int>()
            for i in sents.indices {
                for j in (i + 1)..<min(i + 3, sents.count) where !drop.contains(j) {
                    if isRetake(sents[i], of: sents[j]) { drop.insert(i); break }
                }
            }
            report.retakesRemoved = drop.sorted().map { sents[$0].text }
            sents = sents.enumerated().filter { !drop.contains($0.offset) }.map(\.element)
        }

        // 2. hesitações soltas
        var kept: [Word] = []
        for s in sents {
            for w in s.words {
                let n = normalize(w.text)
                if n.count == 1, hesitations.contains(n[0]) { report.hesitationsRemoved += 1; continue }
                kept.append(w)
            }
        }
        guard !kept.isEmpty else {
            report.finalDuration = total
            return ([Segment(start: 0, end: total)], [], report)
        }
        report.wordCount = kept.count

        // 3. trechos: une palavras próximas; pausas maiores que o estilo são encurtadas,
        //    mas um vão com voz que a transcrição não pegou é mantido inteiro
        let maxPause = options.pauses.maxPause
        let lead = 0.08, tail = 0.14
        var segs: [Segment] = []
        var cur = Segment(start: max(0, kept[0].start - lead), end: kept[0].end)
        for k in 1..<kept.count {
            let prev = kept[k - 1], w = kept[k]
            let gap = w.start - prev.end
            // palavras vizinhas na fala original (nada removido entre elas)
            let sameTake = words.firstIndex(of: prev).map { idx in idx + 1 < words.count && words[idx + 1] == w } ?? false
            if gap <= maxPause || (sameTake && audio.hasVoice(from: prev.end + 0.05, to: w.start - 0.05)) {
                cur.end = w.end
            } else {
                let keep = min(gap, maxPause)
                cur.end = min(prev.end + max(tail, keep / 2), w.start)
                segs.append(cur)
                if gap > maxPause { report.pausesShortened += 1 }
                cur = Segment(start: max(cur.end, w.start - max(lead, keep / 2)), end: w.end)
            }
        }
        cur.end = min(total, cur.end + tail)
        segs.append(cur)
        segs = segs.filter { $0.duration > 0.05 }
        report.finalDuration = segs.reduce(0) { $0 + $1.duration }
        return (segs, kept, report)
    }

    /// Converte um tempo do vídeo original para o tempo no vídeo final.
    static func map(_ t: Double, through segs: [Segment]) -> Double? {
        var acc = 0.0
        for s in segs {
            if t < s.start { return nil }
            if t <= s.end { return acc + (t - s.start) }
            acc += s.duration
        }
        return nil
    }
}
