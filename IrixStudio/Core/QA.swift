import Foundation
import AVFoundation

/// Porte de nexora/qa.py: o Revisor só usa critérios explícitos e mensuráveis.
struct QACheck: Identifiable {
    var id: String { name }
    var name: String
    var criterion: String
    var measured: String
    var passed: Bool
    var detail = ""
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
    static func prefix(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: inout Timeline, samples: [Float], sr: Double, vision: VisionData?) -> [String] {
        var done: [String] = []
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
            tl.captions = TimelineBuilder.buildCaptions(tr, tl, plan, TimelineBuilder.removedWordSet(plan), style: tl.captionStyle, sidOf: TimelineBuilder.wordSentenceMap(an))
            var pos = tl.captionPos
            if let vision, plan.params.faceTracking, let p = TimelineBuilder.captionPosition(tl, vision) { pos.y = p.y; pos.align = p.align }
            tl.captionPos = pos
        }
    }

    /// revisão do vídeo pronto (sem re-transcrição, como o modo leve do Windows)
    static func review(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ tl: Timeline, videoURL: URL, vision: VisionData?) async -> [QACheck] {
        var checks = staticChecks(tr, an, plan, tl, samples: [], sr: 16000).checks
        let st = plan.style
        let asset = AVURLAsset(url: videoURL)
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
            checks.append(QACheck(name: "exposicao", criterion: "Luminância média do vídeo final entre 85 e 160 (escala 0-255)", measured: String(format: "%.1f", y), passed: 85 <= y && y <= 160))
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
            let lim = (Broll.coverage[plan.params.style] ?? 0.2) * 1.5
            let concl = plan.structure["conclusao"] ?? []
            let badPos = auto.filter { $0.outStart < 3 || concl.contains($0.sentenceId ?? -1) || plan.highlightIds.contains($0.sentenceId ?? -1) }
            let invalid = tl.broll.filter { !FileManager.default.fileExists(atPath: $0.file) }.count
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
        if !tl.sfx.isEmpty {
            let (pm0, spacing) = SFXPlanner.density[plan.params.style] ?? (6, 2.0)
            let pm = Double(pm0) * (1 + 0.5 * Double(max(-1, min(1, plan.params.sfxAmount))))
            let rate = Double(tl.sfx.count) / max(tl.duration, 1) * 60
            let minGap = zip(tl.sfx, tl.sfx.dropFirst()).map { $1.t - $0.t }.min() ?? 99
            checks.append(QACheck(name: "efeitos_sonoros", criterion: String(format: "No máximo %.0f efeitos por minuto, separados por >= %.1f s", pm, spacing),
                                  measured: String(format: "%d efeitos, %.1f/min, menor intervalo %.2f s", tl.sfx.count, rate, minGap), passed: rate <= pm + 0.5 && minGap >= spacing - 0.01))
        }
        return checks
    }
}
