import Foundation
import AVFoundation

/// Porte de nexora/qa.py: o Revisor só usa critérios explícitos e mensuráveis.
enum QAFix { case gamma(Double), shiftCaptions(Double), musicDb(Double) }

struct QACheck: Identifiable, Codable {
    var id: String { name }
    var name: String
    var criterion: String
    var measured: String
    var passed: Bool
    var detail = ""
    var fix: QAFix? = nil
    enum CodingKeys: String, CodingKey { case name, criterion, measured, passed, detail }
}

enum QA {
    static func rms(_ s: [Float], sr: Double, _ t: Double, _ win: Double) -> Double {
        let a = max(0, Int((t - win / 2) * sr)), b = min(s.count, Int((t + win / 2) * sr))
        guard b > a else { return -99 }
        var sum = 0.0
        for i in a..<b { let v = Double(s[i]); sum += v * v }
        return 20 * log10(sqrt(sum / Double(b - a)) + 1e-9)
    }

    struct Edge { var clip: Int; var edge: String; var t: Double }

    /// critérios que dependem só da timeline e do áudio original (rodam antes do render)
    static func staticChecks(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline, samples: [Float], sr: Double) -> (checks: [QACheck], clipped: [Int], edges: [Edge], split: Bool) {
        var checks: [QACheck] = []
        let W = tr.words
        let removed = TimelineBuilder.removedWordSet(plan)
        let manualOut = plan.decisions.filter { $0.action == "remove_range" }.map(\.start)
        let manualIn = plan.decisions.filter { $0.action == "remove_range" }.map(\.end)
        func manualEdge(_ t: Double, _ e: String) -> Bool { (e == "out" ? manualOut : manualIn).contains { abs(t - $0) < 0.06 } }
        let S = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let must = plan.order.flatMap { S[$0]?.wordIdx ?? [] }.filter { !removed.contains($0) }
        var clipped: [Int] = []
        for i in must {
            let w = W[i], mid = (w.start + w.end) / 2
            guard let c = tl.clips.first(where: { $0.srcIn - 1e-3 <= mid && mid <= $0.srcOut + 1e-3 }) else { clipped.append(i); continue }
            let contPrev = tl.clips.contains { abs($0.srcOut - c.srcIn) < 1e-3 }
            let contNext = tl.clips.contains { abs($0.srcIn - c.srcOut) < 1e-3 }
            if (w.start < c.srcIn + 0.015 && !contPrev && !manualEdge(c.srcIn, "in")) || (w.end > c.srcOut - 0.015 && !contNext && !manualEdge(c.srcOut, "out")) { clipped.append(i) }
        }
        checks.append(QACheck(name: "palavras_inteiras", criterion: "Toda palavra mantida está inteira dentro de um clipe, com folga >= 15 ms nos cortes",
                              measured: "\(clipped.count)", passed: clipped.isEmpty,
                              detail: clipped.isEmpty ? "" : "Palavras no limite: " + clipped.prefix(8).map { String(format: "\"%@\" (%.2fs)", W[$0].text, W[$0].start) }.joined(separator: ", ")))
        var bad: [Edge] = []
        if !samples.isEmpty {
            let lv = stride(from: 0, to: must.count, by: 3).map { rms(samples, sr: sr, (W[must[$0]].start + W[must[$0]].end) / 2, 0.1) }
            let ref = lv.isEmpty ? -20 : VisionData.median(lv)
            var frames: [Double] = []
            var k = 0
            while k + 800 <= samples.count { var s = 0.0; for j in k..<(k + 800) { let v = Double(samples[j]); s += v * v }; frames.append(20 * log10(sqrt(s / 800) + 1e-9)); k += 800 }
            let sorted = frames.sorted()
            let floor = sorted.isEmpty ? -60 : sorted[Int(Double(sorted.count - 1) * 0.10)]
            let thr = max(ref - 14, floor + 8)
            let dur = Double(samples.count) / sr
            for (k, c) in tl.clips.enumerated() {
                let prevCont = k > 0 && abs(tl.clips[k - 1].srcOut - c.srcIn) < 1e-3
                let nextCont = k + 1 < tl.clips.count && abs(tl.clips[k + 1].srcIn - c.srcOut) < 1e-3
                if !prevCont && c.srcIn > 0.08 && !manualEdge(c.srcIn, "in") && rms(samples, sr: sr, c.srcIn + 0.01, 0.02) > thr { bad.append(Edge(clip: k, edge: "in", t: c.srcIn)) }
                if !nextCont && c.srcOut < dur - 0.08 && !manualEdge(c.srcOut, "out") && rms(samples, sr: sr, c.srcOut - 0.01, 0.02) > thr { bad.append(Edge(clip: k, edge: "out", t: c.srcOut)) }
            }
            checks.append(QACheck(name: "cortes_suaves", criterion: "Nível do áudio em cada ponto de corte <= max(fala - 14 dB, ruído de fundo + 8 dB)",
                                  measured: String(format: "%d cortes com som (fala %.1f dBFS, ruído %.1f dBFS)", bad.count, ref, floor), passed: bad.isEmpty,
                                  detail: bad.prefix(8).map { String(format: "clipe %d (%@) em %.2fs", $0.clip, $0.edge, $0.t) }.joined(separator: "; ")))
        }
        let longest = tl.clips.map(\.duration).max() ?? 0
        let lim = plan.style.maxStatic
        checks.append(QACheck(name: "trechos_longos", criterion: String(format: "Nenhum plano sem mudança visual por mais de %.1fs (+0,5s de tolerância)", lim),
                              measured: String(format: "%.2f s", longest), passed: longest <= lim + 0.5))
        return (checks, clipped, bad, longest > lim + 0.5)
    }

    /// corrige antes do render (bordas de palavras, cortes sobre som, planos longos) e recalcula zoom, rosto e legendas
    /// nunca cortar fala: os tempos das palavras do reconhecimento são aproximados (às vezes um chute proporcional),
    /// então cada ponto de corte é levado para a pausa real mais próxima no áudio (ou, sem pausa, para o ponto mais
    /// baixo entre as duas palavras). Para trás conta em dobro: na dúvida, mantém fala em vez de comer.
    static func protectWords(_ tr: Transcript, _ tl: inout Timeline, samples: [Float], sr: Double, removed: Set<Int> = []) -> Int {
        let W = tr.words
        guard !tl.clips.isEmpty, !W.isEmpty else { return 0 }
        let hop = 0.01
        let dur = max(tr.duration, Double(samples.count) / sr)
        var fixed = 0
        guard samples.count > Int(sr) else {
            // sem áudio: só garante sobra mínima
            for i in tl.clips.indices {
                let c = tl.clips[i]
                let inside = W.indices.filter { !removed.contains($0) && W[$0].start >= c.srcIn - 0.05 && W[$0].start < c.srcOut - 0.02 }
                guard let f = inside.first, let l = inside.last else { continue }
                let nx = l + 1 < W.count ? W[l + 1].start - 0.03 : dur
                if W[l].end + 0.12 < nx, tl.clips[i].srcOut < W[l].end + 0.12 { tl.clips[i].srcOut = W[l].end + 0.12; fixed += 1 }
                let pv = f > 0 ? W[f - 1].end + 0.03 : 0
                if W[f].start - 0.08 > pv, tl.clips[i].srcIn > W[f].start - 0.08 { tl.clips[i].srcIn = W[f].start - 0.08; fixed += 1 }
            }
            return fixed
        }
        // energia a cada 10 ms (janela de 30 ms)
        let n = Int(Double(samples.count) / sr / hop)
        var e = [Double](repeating: -99, count: n)
        for k in 0..<n { e[k] = rms(samples, sr: sr, Double(k) * hop, 0.03) }
        let sorted = e.filter { $0 > -95 }.sorted()
        let thr = sorted.isEmpty ? -50 : max(sorted[Int(Double(sorted.count) * 0.15)] + 8, -55)
        func idx(_ t: Double) -> Int { max(0, min(n - 1, Int(t / hop))) }
        /// pausas (>= 60 ms abaixo do limiar) dentro de [lo, hi]
        func pauses(_ lo: Double, _ hi: Double) -> [(Double, Double)] {
            var out: [(Double, Double)] = []
            var k = idx(lo), start: Int? = nil
            let end = idx(hi)
            while k <= end {
                if e[k] < thr { if start == nil { start = k } } else if let s0 = start { if k - s0 >= 6 { out.append((Double(s0) * hop, Double(k) * hop)) }; start = nil }
                k += 1
            }
            if let s0 = start, end - s0 >= 6 { out.append((Double(s0) * hop, Double(end) * hop)) }
            return out
        }
        func lowest(_ lo: Double, _ hi: Double) -> Double {
            var best = idx(lo), bv = Double.greatestFiniteMagnitude
            for k in idx(lo)...max(idx(lo), idx(hi)) {
                let m = (e[max(0, k - 2)] + e[k] + e[min(n - 1, k + 2)]) / 3
                if m < bv { bv = m; best = k }
            }
            return Double(best) * hop
        }
        for i in tl.clips.indices {
            let c = tl.clips[i]
            let inside = W.indices.filter { !removed.contains($0) && W[$0].start >= c.srcIn - 0.05 && W[$0].start < c.srcOut - 0.02 }
            guard let f = inside.first, let l = inside.last else { continue }
            // fim do trecho: a primeira pausa real logo depois da última palavra que fica
            // (nem antes, para não comer a palavra; nem depois, para não trazer a palavra cortada / repetida)
            let contNext = i + 1 < tl.clips.count && abs(tl.clips[i + 1].srcIn - c.srcOut) < 0.03
            if !contNext {
                let next: Word? = l + 1 < W.count ? W[l + 1] : nil
                let lo = max(W[l].start + 0.1, W[l].end - 0.1)
                // a palavra seguinte foi tirada (por você ou como repetição): o corte não pode entrar nela
                let hi = next.map { removed.contains(l + 1) ? min($0.start - 0.02, W[l].end + 0.6) : min($0.end - 0.06, W[l].end + 0.6) } ?? min(dur, W[l].end + 0.8)
                if hi > lo {
                    var cut: Double
                    if let p = pauses(lo, hi).first {
                        cut = p.0 + min(0.08, (p.1 - p.0) / 2)
                    } else {
                        cut = lowest(max(lo, W[l].end - 0.05), min(hi, W[l].end + 0.25))
                    }
                    cut = (cut * 1000).rounded() / 1000
                    if abs(cut - c.srcOut) > 0.01 && cut > c.srcIn + 0.2 { tl.clips[i].srcOut = cut; fixed += 1 }
                }
            }
            // início do trecho: a última pausa real logo antes da primeira palavra que fica
            let contPrev = i > 0 && abs(tl.clips[i - 1].srcOut - c.srcIn) < 0.03
            if !contPrev {
                let prev: Word? = f > 0 ? W[f - 1] : nil
                let lo = prev.map { removed.contains(f - 1) ? max($0.end + 0.02, W[f].start - 0.6) : max($0.start + 0.06, W[f].start - 0.6) } ?? max(0, W[f].start - 0.8)
                let hi = min(W[f].end - 0.08, W[f].start + 0.1)
                if hi > lo {
                    var cut: Double
                    if let p = pauses(lo, hi).last {
                        cut = p.1 - min(0.06, (p.1 - p.0) / 2)
                    } else {
                        cut = lowest(max(lo, W[f].start - 0.25), min(hi, W[f].start + 0.05))
                    }
                    cut = max(0, (cut * 1000).rounded() / 1000)
                    if abs(cut - c.srcIn) > 0.01 && cut < tl.clips[i].srcOut - 0.2 { tl.clips[i].srcIn = cut; fixed += 1 }
                }
            }
        }
        return fixed
    }

    /// sua regra: tudo o que você gravou aparece no vídeo. Uma frase tirada como "repetição" ou "melhor take" só pode sair
    /// se o conteúdo dela estiver mesmo em outra frase que ficou. Devolve as frases que sumiriam sem ter outra versão.
    static func lostSpeech(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan) -> [(sid: Int, text: String)] {
        var deliberate = ["Removida manualmente", "Falso começo", "Fora do assunto", "Duração alvo"]
        // "escolher a melhor parte": a tentativa errada sai mesmo tendo palavras que a certa não tem (era justamente o erro)
        if plan.params.retakesStrict { deliberate += ["Gravação repetida", "Repetição", "Melhor take"] }
        let dropped = plan.decisions.filter { d in d.action == "drop" && d.ref != nil && !deliberate.contains { d.reason.hasPrefix($0) } }.compactMap(\.ref)
        guard !dropped.isEmpty else { return [] }
        let removed = TimelineBuilder.removedWordSet(plan)
        let keptIds = Set(plan.keptSentenceIds)
        var keptToks: [String: Int] = [:]
        for s in an.sentences where keptIds.contains(s.id) {
            for i in s.wordIdx where !removed.contains(i) && i < tr.words.count {
                for t in toks([tr.words[i].text]) { keptToks[t, default: 0] += 1 }
            }
        }
        func content(_ text: String) -> [String] { toks([text]).filter { !TextUtil.stopwords.contains($0) && $0.count > 2 } }
        var lost: [(Int, String)] = []
        for sid in Set(dropped).sorted() {
            guard let s = an.sentences.first(where: { $0.id == sid }) else { continue }
            let c = content(s.text)
            guard c.count >= 2 else { continue }                      // "é…", "então": nada a perder
            let covered = c.filter { keptToks[$0, default: 0] > 0 }.count
            if Double(covered) / Double(c.count) < 0.6 { lost.append((sid, s.text)) }
        }
        return lost
    }

    static func prefix(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: inout Timeline, samples: [Float], sr: Double, vision: VisionData?) -> [String] {
        var done: [String] = []
        let prot = protectWords(tr, &tl, samples: samples, sr: sr, removed: TimelineBuilder.removedWordSet(plan))
        if prot > 0 { done.append("\(prot) ponto(s) de corte afastado(s) da fala para não cortar palavra ao meio"); rederive(tr, an, plan, &tl, vision: vision) }
        var last = ""
        let W = tr.words
        let removed = TimelineBuilder.removedWordSet(plan)
        for _ in 0..<3 {
            let r = staticChecks(tr, an, plan, tl, samples: samples, sr: sr)
            let sig = "\(r.clipped)|\(r.edges.map { "\($0.clip)\($0.edge)" })|\(r.split)"
            if (r.clipped.isEmpty && r.edges.isEmpty && !r.split) || sig == last { break }
            last = sig
            if !r.clipped.isEmpty {
                for i in r.clipped {
                    let w = W[i], mid = (w.start + w.end) / 2
                    guard let ci = tl.clips.firstIndex(where: { $0.srcIn - 0.3 <= mid && mid <= $0.srcOut + 0.3 }) else { continue }
                    if w.start < tl.clips[ci].srcIn + 0.015 {
                        let lo = i > 0 ? W[i - 1].end + 0.01 : 0
                        tl.clips[ci].srcIn = (max(lo, min(tl.clips[ci].srcIn, w.start - 0.05)) * 1000).rounded() / 1000
                    }
                    if w.end > tl.clips[ci].srcOut - 0.015 {
                        let hi = i + 1 < W.count ? W[i + 1].start - 0.01 : w.end + 0.1
                        tl.clips[ci].srcOut = (min(hi, max(tl.clips[ci].srcOut, w.end + 0.06)) * 1000).rounded() / 1000
                    }
                }
                done.append("Bordas ampliadas em \(r.clipped.count) palavra(s) no limite do corte")
            }
            if !r.edges.isEmpty {
                for e in r.edges where e.clip < tl.clips.count {
                    let c = tl.clips[e.clip]
                    if e.edge == "out" {
                        let lastEnd = W.filter { c.srcIn <= $0.start && $0.end <= c.srcOut + 0.05 }.map(\.end).max() ?? c.srcOut - 0.1
                        let nxt = W.filter { $0.start > c.srcOut - 0.01 }.map(\.start).min() ?? c.srcOut + 0.2
                        let cands = (-6...12).map { c.srcOut + Double($0) * 0.01 }.filter { lastEnd + 0.02 <= $0 && $0 <= nxt - 0.01 && $0 >= 0 }
                        if let best = cands.min(by: { rms(samples, sr: sr, $0, 0.02) < rms(samples, sr: sr, $1, 0.02) }) { tl.clips[e.clip].srcOut = (best * 1000).rounded() / 1000 }
                    } else {
                        let first = W.filter { c.srcIn - 0.05 <= $0.start && $0.end <= c.srcOut }.map(\.start).min() ?? c.srcIn + 0.1
                        let prv = W.filter { $0.end < c.srcIn + 0.01 }.map(\.end).max() ?? c.srcIn - 0.2
                        let cands = (-12...6).map { c.srcIn + Double($0) * 0.01 }.filter { max(0, prv + 0.01) <= $0 && $0 <= first - 0.02 }
                        if let best = cands.min(by: { rms(samples, sr: sr, $0, 0.02) < rms(samples, sr: sr, $1, 0.02) }) { tl.clips[e.clip].srcIn = (best * 1000).rounded() / 1000 }
                    }
                }
                done.append("\(r.edges.count) ponto(s) de corte movido(s) para o instante mais silencioso próximo")
            }
            if r.split {
                let n0 = tl.clips.count
                tl.clips = TimelineBuilder.splitLongClips(tr, tl.clips, maxStatic: plan.style.maxStatic, removed: removed)
                done.append("\(tl.clips.count - n0) plano(s) longo(s) dividido(s) com mudança de enquadramento")
            }
            rederive(tr, an, plan, &tl, vision: vision)
        }
        let prot2 = protectWords(tr, &tl, samples: samples, sr: sr, removed: TimelineBuilder.removedWordSet(plan))
        if prot2 > 0 { rederive(tr, an, plan, &tl, vision: vision) }
        return done
    }

    static func rederive(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: inout Timeline, vision: VisionData?) {
        TimelineBuilder.assignVisuals(tr, an, plan, &tl.clips, plan.style)
        if let vision, plan.params.faceTracking {
            for i in tl.clips.indices {
                if let f = vision.faceFocus(tl.clips[i].srcIn, tl.clips[i].srcOut) { tl.clips[i].focusX = f.0; tl.clips[i].focusY = f.1 } else { tl.clips[i].focusX = nil; tl.clips[i].focusY = nil }
            }
        }
        if plan.params.captions {
            tl.captions = TimelineBuilder.shiftCaptions(TimelineBuilder.buildCaptions(tr, tl, plan, TimelineBuilder.removedWordSet(plan), style: tl.captionStyle, sidOf: TimelineBuilder.wordSentenceMap(an)), plan.params.captionShift)
            var pos = tl.captionPos
            if let vision, plan.params.faceTracking, let p = TimelineBuilder.captionPosition(tl, vision) { pos.y = p.y; pos.align = p.align }
            tl.captionPos = pos
        }
    }

    static func toks(_ words: [String]) -> [String] {
        let m = ["um": "1", "uma": "1", "dois": "2", "duas": "2", "três": "3", "quatro": "4", "cinco": "5", "seis": "6", "sete": "7", "oito": "8", "nove": "9", "dez": "10"]
        return words.flatMap { TextUtil.norm($0).split(separator: " ").map { m[String($0)] ?? String($0) } }
    }

    /// revisão do vídeo pronto: re-transcreve o vídeo final (mensagem, sincronia das legendas, frases preservadas) e mede o resto
    static func review(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline, videoURL: URL, vision: VisionData?, retranscribe: Bool = true, audioStats: AudioEngine.Stats? = nil) async -> [QACheck] {
        var checks = staticChecks(tr, an, plan, tl, samples: [], sr: 16000).checks
        let lost = plan.params.cutMode == "inteiro" || plan.params.cutMode == "tudo" ? [] : lostSpeech(tr, an, plan)
        checks.append(QACheck(name: "nada_sumiu", criterion: "Toda frase gravada aparece no vídeo; só sai repetição cuja fala existe em outra frase que ficou (ou o que você mandou tirar)",
                              measured: lost.isEmpty ? "nenhuma frase perdida" : lost.map { "\"\($0.text.prefix(50))\"" }.joined(separator: "; "), passed: lost.isEmpty))
        let st = plan.style
        let asset = AVURLAsset(url: videoURL)
        if retranscribe, let audio = try? await AudioAnalysis.load(from: videoURL), let outWords = try? await Transcriber.transcribe(audio, progress: { _ in }), !outWords.isEmpty {
            let removed = TimelineBuilder.removedWordSet(plan)
            var exp: [Int] = []
            for c in tl.clips { for (i, w) in tr.words.enumerated() where !removed.contains(i) { let mid = (w.start + w.end) / 2; if c.srcIn <= mid && mid <= c.srcOut { exp.append(i) } } }
            let expT = toks(exp.map { tr.words[$0].text }), outT = toks(outWords.map(\.text))
            let matched = SeqTokens.blocks(expT, outT).reduce(0) { $0 + $1.size }
            let recall = Double(matched) / Double(max(1, expT.count))
            let contentExp = expT.filter { !TextUtil.stopwords.contains($0) }
            let missing = SeqTokens.missing(expT, outT).filter { !TextUtil.stopwords.contains($0) && $0.count > 2 }
            let ok = recall >= 0.92 && missing.count <= max(1, Int(0.03 * Double(contentExp.count)))
            checks.append(QACheck(name: "mensagem_preservada", criterion: "Re-transcrição do vídeo final contém >= 92% das palavras esperadas e <= 3% das palavras de conteúdo ausentes",
                                  measured: String(format: "recall %.3f, ausentes: %@", recall, missing.prefix(15).joined(separator: ", ")), passed: ok,
                                  detail: "Diferenças podem vir de erro do reconhecimento de fala; confira os trechos listados."))
            if !tl.captions.isEmpty {
                let capWords = tl.captions.flatMap { $0.words }
                let ct = toks(capWords.map(\.text)), ot = toks(outWords.map(\.text))
                if ct.count == capWords.count && ot.count == outWords.count {
                    var offs: [Double] = []
                    for bl in SeqTokens.blocks(ct, ot) { for k in 0..<bl.size { offs.append(capWords[bl.i + k].outStart - outWords[bl.j + k].start) } }
                    if !offs.isEmpty {
                        let med = VisionData.median(offs)
                        let p95 = offs.map { abs($0) }.sorted()[Int(0.95 * Double(offs.count - 1))]
                        let okS = abs(med) <= 0.12 && p95 <= 0.30
                        checks.append(QACheck(name: "legendas_sincronizadas", criterion: "Desvio mediano entre legenda e fala <= 120 ms e p95 <= 300 ms (medido na re-transcrição)",
                                              measured: String(format: "mediana %.3fs, p95 %.3fs, %d palavras", med, p95, offs.count), passed: okS,
                                              fix: (!okS && abs(med) > 0.08) ? .shiftCaptions(-med) : nil))
                    }
                }
            }
            if !plan.params.preservePhrases.isEmpty {
                let full = toks(outWords.map(\.text)).joined(separator: " ")
                let res = plan.params.preservePhrases.map { ph -> Bool in let p = toks([ph]).joined(separator: " "); return Double(SeqMatch.longestMatch(full, p)) >= 0.8 * Double(p.count) }
                checks.append(QACheck(name: "frases_preservadas", criterion: "Cada frase pedida para preservar aparece no vídeo final (>= 80% dos caracteres)",
                                      measured: zip(plan.params.preservePhrases, res).map { "\($0.0): \($0.1 ? "sim" : "não")" }.joined(separator: "; "), passed: res.allSatisfy { $0 }))
            }
        }
        if let s = audioStats, let m = s.musicLufs {
            let diff = s.voiceLufs - m
            checks.append(QACheck(name: "musica_nao_cobre_voz", criterion: "Voz ao menos 12 LU acima da trilha (após ducking)", measured: String(format: "voz %.1f, trilha %.1f, diferença %.1f LU", s.voiceLufs, m, diff),
                                  passed: diff >= 12, fix: diff < 12 ? .musicDb(-(12 - diff + 2)) : nil))
        }
        // loudness final
        if let audio = try? await AudioEngine.readSource(videoURL) {
            let lufs = AudioEngine.integratedLoudness(audio)
            let peak = audio.map { $0.map { abs($0) }.max() ?? 0 }.max() ?? 0
            let tp = 20 * log10(Double(peak) + 1e-9)
            checks.append(QACheck(name: "loudness", criterion: String(format: "Loudness integrada %.0f ±1 LUFS e pico <= -1 dB", tl.audio.lufs),
                                  measured: String(format: "%.2f LUFS, pico %.1f dB", lufs, tp), passed: abs(lufs - tl.audio.lufs) <= 1 && tp <= -1))
        }
        // enquadramento
        let vt = try? await asset.loadTracks(withMediaType: .video).first
        let size = (try? await vt?.load(.naturalSize)) ?? .zero
        let ar = size.height > 0 ? Double(size.width / size.height) : 0
        let cr = tl.crop
        let inBounds = cr.x >= 0 && cr.y >= 0 && cr.x + cr.w <= Double(an.visual.width) + 1 && cr.y + cr.h <= Double(an.visual.height) + 1
        let maxZoom = tl.clips.map { max($0.zoomStart, $0.zoomEnd) }.max() ?? 1
        let upscale = cr.h > 0 ? Double(tl.height) * maxZoom / cr.h : 1
        checks.append(QACheck(name: "enquadramento", criterion: "Proporção de saída igual ao formato pedido, recorte dentro da imagem e zoom máximo <= 1.30x",
                              measured: String(format: "%.0fx%.0f, zoom %.2fx, ampliação %.2fx", size.width, size.height, maxZoom, upscale),
                              passed: abs(ar - Double(tl.width) / Double(tl.height)) < 0.01 && inBounds && maxZoom <= 1.3, detail: upscale > 1.5 ? "Ampliação > 1.5x sobre o original reduz nitidez." : ""))
        // pausas
        let removed = TimelineBuilder.removedWordSet(plan)
        var exp: [(Double, Double)] = []
        for (c, o) in zip(tl.clips, tl.clipOutStarts()) {
            for (i, w) in tr.words.enumerated() where !removed.contains(i) { let mid = (w.start + w.end) / 2; if c.srcIn <= mid && mid <= c.srcOut { exp.append((o + w.start - c.srcIn, o + w.end - c.srcIn)) } }
        }
        let maxGap = zip(exp, exp.dropFirst()).map { $1.0 - $0.1 }.max() ?? 0
        let limGap = max(st.dramaticMax, plan.params.keepPauseBeforeFinal ? 2.2 : 0) + 0.35
        checks.append(QACheck(name: "pausas", criterion: String(format: "Nenhum silêncio entre palavras maior que %.2fs no vídeo final", limGap), measured: String(format: "%.2f s", maxGap), passed: maxGap <= limGap))
        let dur = (try? await asset.load(.duration).seconds) ?? tl.duration
        if let tgt = plan.params.targetDuration {
            checks.append(QACheck(name: "duracao", criterion: String(format: "Duração <= alvo + 10%% (%.1fs)", tgt * 1.1), measured: String(format: "%.2f s", dur),
                                  passed: dur <= tgt * 1.1 || !plan.params.allowDropForDuration,
                                  detail: dur <= tgt * 1.1 ? "" : (plan.params.allowDropForDuration ? "O conteúdo protegido (gancho, conclusão, frases preservadas) já excede o alvo." : "Fala preservada inteira, por isso passou do alvo. Para encurtar: \"pode cortar frases\" no chat ou corte na timeline.")))
        }
        let ranges: [String: (Double, Double)] = ["A": (2, 16), "B": (8, 45), "C": (3, 28)]
        let (lo, hi) = ranges[plan.params.style] ?? (0, 999)
        let cpm = Double(tl.clips.count - 1) / max(dur, 1) * 60
        checks.append(QACheck(name: "coerencia_estilo", criterion: "Cortes por minuto entre \(Int(lo)) e \(Int(hi)), legenda '\(st.captions)' e cor '\(st.grade)' aplicadas",
                              measured: String(format: "%.1f cortes/min, legenda %@, cor %@", cpm, tl.captionStyle, tl.grade.look), passed: lo <= cpm && cpm <= hi && tl.captionStyle == st.captions))
        if let at = try? await asset.loadTracks(withMediaType: .audio).first, let vt {
            let a = (try? await at.load(.timeRange).duration.seconds) ?? 0, v = (try? await vt.load(.timeRange).duration.seconds) ?? 0
            let frame = 1 / (tl.fps > 1 ? tl.fps : 30)
            checks.append(QACheck(name: "sincronia_audio_video", criterion: "Diferença entre duração do áudio e do vídeo <= 1 quadro + 1 bloco AAC (~55 ms)",
                                  measured: String(format: "%.4f s", abs(v - a)), passed: abs(v - a) <= frame + 0.025))
        }
        if plan.params.highlightFinal, let last = tl.captions.last {
            checks.append(QACheck(name: "destaque_final", criterion: "Última legenda está em estilo de destaque", measured: last.emphasis ? "sim" : "não", passed: last.emphasis))
        }
        // exposição (8 quadros do vídeo final)
        let gen = AVAssetImageGenerator(asset: asset)
        gen.maximumSize = CGSize(width: 180, height: 320)
        var lumas: [Double] = []
        for k in 0..<8 { if let (img, _) = try? await gen.image(at: CMTime(seconds: dur * (Double(k) + 0.5) / 8, preferredTimescale: 600)) { lumas.append(VisionAnalyzer.measure(img).luma) } }
        if !lumas.isEmpty {
            let y = lumas.reduce(0, +) / Double(lumas.count)
            let okE = 85 <= y && y <= 160
            checks.append(QACheck(name: "exposicao", criterion: "Luminância média do vídeo final entre 85 e 160 (escala 0-255)", measured: String(format: "%.1f", y), passed: okE,
                                  fix: okE ? nil : .gamma(y < 85 ? 1.12 : 0.9)))
        }
        // legenda fora do rosto e rosto no gancho
        if let vision, !tl.captions.isEmpty, let cy = tl.captionPos.y {
            let rel = CaptionRenderer.defs[tl.captionStyle]?.rel ?? 0.074
            let lines = ["classica", "elegante"].contains(tl.captionStyle) ? 2.0 : 1.0
            let half = rel * 1.18 * lines * 0.75 / 2 + 0.01
            var hits = 0, total = 0
            for (c, o) in zip(tl.clips, tl.clipOutStarts()) {
                let z = max(c.zoomStart, c.zoomEnd)
                for f in vision.window(c.srcIn, c.srcOut) {
                    let tOut = o + f.t - c.srcIn
                    guard let face = f.face, !tl.broll.contains(where: { $0.outStart <= tOut && tOut <= $0.outEnd }), tl.captions.contains(where: { $0.outStart <= tOut && tOut <= $0.outEnd }) else { continue }
                    let (top, bottom) = TimelineBuilder.faceOutBox(tl, c, face, z: z)
                    total += 1
                    if cy - half < bottom - 0.04 && cy + half > top { hits += 1 }
                }
            }
            let frac = total > 0 ? Double(hits) / Double(total) : 0
            checks.append(QACheck(name: "legenda_fora_do_rosto", criterion: "Legenda sobrepõe o rosto em no máximo 5% dos quadros com fala e rosto",
                                  measured: "\(Int((frac * 100).rounded()))% de \(total) quadros", passed: frac <= 0.05))
        }
        if let vision {
            var hf: [FrameInfo] = []
            for (c, o) in zip(tl.clips, tl.clipOutStarts()) { hf += vision.window(c.srcIn, c.srcOut).filter { o + $0.t - c.srcIn <= 2.0 } }
            if !hf.isEmpty {
                let fr = Double(hf.filter { $0.face != nil }.count) / Double(hf.count)
                checks.append(QACheck(name: "rosto_no_gancho", criterion: "Rosto visível em >= 80% dos 2 primeiros segundos", measured: "\(Int((fr * 100).rounded()))%", passed: fr >= 0.8,
                                      detail: fr < 0.8 ? "Sem rosto na abertura: avalie começar por outro trecho." : ""))
            }
        }
        if !tl.broll.isEmpty {
            let auto = tl.broll.filter { !$0.manual }
            let cov = auto.reduce(0) { $0 + $1.outEnd - $1.outStart } / max(tl.duration, 0.1)
            let rhythm = plan.params.brollRhythm == "palavra"
            let lim = rhythm ? 0.8 : (Broll.coverage[plan.params.style] ?? 0.2) * 1.5
            let concl = plan.structure["conclusao"] ?? []
            let badPos = rhythm ? [] : auto.filter { $0.outStart < 3 || concl.contains($0.sentenceId ?? -1) || plan.highlightIds.contains($0.sentenceId ?? -1) }
            let invalid = tl.broll.filter { $0.kind != "word" && $0.kind != "versus" && !FileManager.default.fileExists(atPath: $0.file) }.count
            let minRel = auto.map(\.relevance).min() ?? 1
            checks.append(QACheck(name: "broll", criterion: "B-roll automático cobre <= \(Int(lim * 100))% do vídeo, fora do gancho (3 s), da conclusão e dos destaques; arquivos válidos",
                                  measured: "\(tl.broll.count) inserções (\(tl.broll.count - auto.count) suas), cobertura \(Int(cov * 100))%, fora de posição \(badPos.count), inválidos \(invalid)",
                                  passed: cov <= lim && badPos.isEmpty && invalid == 0 && minRel >= 0.5))
        }
        if let lg = tl.logo {
            checks.append(QACheck(name: "logo_segura", criterion: "Logo fora das áreas dos botões das redes, sobre o rosto em <= 5% dos quadros e sem cobrir a legenda",
                                  measured: String(format: "%@: rosto %.0f%%, botões %.0f%%, legenda %.0f%%", lg.pos, lg.faceOverlap * 100, lg.uiOverlap * 100, lg.captionOverlap * 100),
                                  passed: lg.uiOverlap <= 0.01 && lg.faceOverlap <= 0.05 && lg.captionOverlap <= 0.05, detail: lg.reason))
        }
        let autoSfx = tl.sfx.filter { $0.reason != "colocado por você" && !$0.reason.contains("ritmo") }
        if !autoSfx.isEmpty {
            let (pm, spacing) = SFXPlanner.limits(plan.params)
            let rate = Double(autoSfx.count) / max(tl.duration, 1) * 60
            let minGap = zip(autoSfx, autoSfx.dropFirst()).map { $1.t - $0.t }.min() ?? 99
            checks.append(QACheck(name: "efeitos_sonoros", criterion: String(format: "No máximo %.0f efeitos por minuto, separados por >= %.1f s", pm, spacing),
                                  measured: String(format: "%d efeitos automáticos, %.1f/min, menor intervalo %.2f s", autoSfx.count, rate, minGap), passed: rate <= pm + 0.5 && minGap >= spacing - 0.01))
        }
        return checks
    }
}
