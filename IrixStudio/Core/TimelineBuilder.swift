import Foundation

/// Porte de nexora/timeline.py: plano → timeline concreta (clipes, zoom, transições, legendas, cor, posição da legenda).
struct Range { var a: Double; var b: Double; var sid: Int; var first: Int; var last: Int }

enum TimelineBuilder {
    static let minTail = 0.12
    static let minHead = 0.07
    static let faceYOut = 0.42

    static func computeRanges(_ tr: Transcript, _ an: Analysis, _ order: [Int], _ removed: Set<Int>, _ st: StylePreset, _ params: EditParams) -> [Range] {
        let W = tr.words
        let n = W.count
        let byId = Dictionary(uniqueKeysWithValues: an.sentences.map { ($0.id, $0) })
        let dramatic = Set(an.pauses.filter { $0.kind == "dramatic" }.map { "\(Int(($0.start * 1000).rounded()))-\(Int(($0.end * 1000).rounded()))" })
        let finalIds = Set(an.sentences.filter { $0.has("final") }.map(\.id))

        var runs: [(Int, [Int])] = []
        for sid in order {
            guard let s = byId[sid] else { continue }
            var cur: [Int] = []
            for i in s.wordIdx where !removed.contains(i) {
                if let last = cur.last, i != last + 1 { runs.append((sid, cur)); cur = [] }
                cur.append(i)
            }
            if !cur.isEmpty { runs.append((sid, cur)) }
        }

        var rngs: [Range] = []
        for (sid, r) in runs {
            let f = r[0], l = r.last!
            let lo = f > 0 ? W[f - 1].end + 0.02 : 0
            let hi = l + 1 < n ? W[l + 1].start - 0.02 : max(tr.duration, W[l].end + st.padPost)
            var a = max(lo, W[f].start - st.padPre, 0)
            var b = min(hi, W[l].end + st.padPost)
            a = min(a, W[f].start)
            b = max(b, W[l].end)
            if !an.voiced.isEmpty {
                if let iv = VoiceActivity.intervalAt(an.voiced, W[f].start), iv.0 < a - 0.06 { a = max(lo, iv.0 - 0.04, W[f].start - 0.6) }
                if let iv = VoiceActivity.intervalAt(an.voiced, W[l].end), iv.1 > b + 0.06 { b = min(hi, iv.1 + 0.04, W[l].end + 0.6) }
            }
            rngs.append(Range(a: a, b: b, sid: sid, first: f, last: l))
        }

        var out: [Range] = []
        for var r in rngs {
            if var prev = out.last, r.first == prev.last + 1 {
                let e1 = W[prev.last].end, s2 = W[r.first].start
                let g = s2 - e1
                let sameSentence = prev.sid == r.sid
                let key = "\(Int((e1 * 1000).rounded()))-\(Int((s2 * 1000).rounded()))"
                let S: Double
                if params.silenceMode == "curto" {
                    S = min(g, sameSentence ? 0.12 : min(st.gap, 0.15))
                } else if dramatic.contains(key) {
                    S = min(g, (params.keepPauseBeforeFinal && finalIds.contains(r.sid)) ? 2.2 : st.dramaticMax)
                } else if params.keepPauseBeforeFinal && finalIds.contains(r.sid) && !sameSentence {
                    S = min(g, 2.2)
                } else if sameSentence {
                    S = min(g, max(st.gap * 1.5, 0.15))
                } else {
                    S = min(g, st.gap)
                }
                let isl = VoiceActivity.islands(an.voiced, e1 + 0.12, s2 - 0.12)
                if g <= S + minTail + minHead + 0.03 {
                    prev.b = r.b; prev.last = r.last
                    out[out.count - 1] = prev
                    continue
                }
                let tail = max(minTail, S * 0.6)
                let head = max(minHead, S - tail)
                prev.b = e1 + tail
                r.a = s2 - head
                if !isl.isEmpty {
                    let x0 = isl[0].0, y1 = isl.last!.1
                    if y1 - x0 + S >= g - 0.1 {
                        prev.b = r.b; prev.last = r.last
                        out[out.count - 1] = prev
                        continue
                    }
                    if (x0 - e1) <= (s2 - y1) { prev.b = max(prev.b, y1 + 0.1) } else { r.a = min(r.a, x0 - 0.1) }
                }
                out[out.count - 1] = prev
            }
            out.append(r)
        }
        return applyCutGaps(out, W, params.cutGaps)
    }

    static func applyCutGaps(_ rngs: [Range], _ W: [Word], _ gaps: [[Double]]) -> [Range] {
        guard !gaps.isEmpty else { return rngs }
        var out: [Range] = []
        for r in rngs {
            var pieces = [r]
            for gp in gaps.filter({ $0.count == 2 }).sorted(by: { $0[0] < $1[0] }) {
                let ga = gp[0], gb = gp[1]
                var nxt: [Range] = []
                for q in pieces {
                    if gb <= q.a || ga >= q.b { nxt.append(q); continue }
                    let ks = Array(q.first...q.last)
                    let before = ks.filter { W[$0].end <= ga + 0.02 }
                    let after = ks.filter { W[$0].start >= gb - 0.02 }
                    if before.count + after.count < ks.count { nxt.append(q); continue }
                    if let lb = before.last { var x = q; x.b = max(W[lb].end + 0.03, min(q.b, ga)); x.last = lb; nxt.append(x) }
                    if let fa = after.first { var x = q; x.a = min(W[fa].start - 0.03, max(q.a, gb)); x.first = fa; nxt.append(x) }
                }
                pieces = nxt
            }
            out.append(contentsOf: pieces)
        }
        return out
    }

    static func estimateDuration(_ r: [Range]) -> Double { r.reduce(0) { $0 + $1.b - $1.a } }

    static func computeCrop(srcW: Int, srcH: Int, aspect: Aspect, cropX: Double) -> CropRect {
        let (tw, th) = aspect.size
        let ar = Double(tw) / Double(th)
        let sw = Double(srcW), sh = Double(srcH)
        guard sw > 0, sh > 0 else { return CropRect(w: sw, h: sh, x: 0, y: 0) }
        if sw / sh > ar + 1e-3 {
            let cw = ((sh * ar / 2).rounded()) * 2
            return CropRect(w: cw, h: sh, x: ((sw - cw) * max(0, min(1, cropX))).rounded(.down), y: 0)
        } else if sw / sh < ar - 1e-3 {
            let ch = ((sw / ar / 2).rounded()) * 2
            return CropRect(w: sw, h: ch, x: 0, y: ((sh - ch) * 0.4).rounded(.down))
        }
        return CropRect(w: sw, h: sh, x: 0, y: 0)
    }

    static func computeGrade(_ an: Analysis, _ p: EditParams, _ st: StylePreset) -> Grade {
        var g = Grade()
        g.look = (p.colorCorrect || st.grade != "neutral") ? st.grade : "none"
        let v = an.visual
        if p.colorCorrect && v.lumaAvg > 1 {
            let y = max(20, min(235, v.lumaAvg))
            let gam = log(y / 255) / log(118.0 / 255)
            g.gamma = (max(0.80, min(1.45, gam)) * 1000).rounded() / 1000
            if v.satAvg > 1 { g.saturation = (max(0.85, min(1.30, 38.0 / v.satAvg)) * 1000).rounded() / 1000 }
            if v.contrast > 0 && v.contrast < 170 { g.contrast = 1.06 }
        }
        if abs(p.qaGamma - 1) > 1e-3 { g.gamma = (g.gamma * p.qaGamma * 1000).rounded() / 1000 }
        g.userBrightness = p.brightness; g.userContrast = p.contrast; g.userSaturation = p.saturation; g.userTemperature = p.temperature
        return g
    }

    static func wordsInClip(_ tr: Transcript, _ c: Clip, _ removed: Set<Int>) -> [Int] {
        tr.words.indices.filter { !removed.contains($0) && c.srcIn - 1e-3 <= tr.words[$0].start && tr.words[$0].end <= c.srcOut + 1e-3 }
    }

    static func splitLongClips(_ tr: Transcript, _ clips: [Clip], maxStatic: Double, removed: Set<Int>) -> [Clip] {
        var out: [Clip] = []
        var queue = clips
        while !queue.isEmpty {
            let c = queue.removeFirst()
            if c.duration <= maxStatic { out.append(c); continue }
            let idx = wordsInClip(tr, c, removed)
            let mid = c.srcIn + c.duration / 2
            var best: Double? = nil
            for (i, j) in zip(idx, idx.dropFirst()) {
                let cut = (tr.words[i].end + tr.words[j].start) / 2
                if c.srcIn + 1.2 < cut && cut < c.srcOut - 1.2 && (best == nil || abs(cut - mid) < abs(best! - mid)) { best = cut }
            }
            guard let cut = best else { out.append(c); continue }
            var a = c; a.srcOut = cut
            var b = c; b.srcIn = cut; b.transitionIn = "cut"; b.transitionDur = 0; b.sfx = nil; b.label = "split"
            queue.insert(contentsOf: [a, b], at: 0)
        }
        return out
    }

    static func wordSentenceMap(_ an: Analysis) -> [Int: Int] {
        var m: [Int: Int] = [:]
        for s in an.sentences { for i in s.wordIdx { m[i] = s.id } }
        return m
    }

    static func assignVisuals(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, _ clips: inout [Clip], _ st: StylePreset) {
        let za = st.zoomAmount
        var hot = Set(plan.highlightIds)
        if let h = plan.hookId { hot.insert(h) }
        hot.formUnion(an.sentences.filter { $0.has("emphasis") || $0.has("key_message") }.map(\.id))
        let sidOf = wordSentenceMap(an)
        var level = 0.0
        for i in clips.indices {
            let c = clips[i]
            let sids = Set(tr.words.indices.filter { c.srcIn <= tr.words[$0].start && tr.words[$0].end <= c.srcOut + 1e-3 }.compactMap { sidOf[$0] })
            let isHot = !sids.isDisjoint(with: hot)
            let jump = i > 0 && !an.visual.sceneChanges.contains { clips[i - 1].srcOut - 0.05 <= $0 && $0 <= c.srcIn + 0.05 }
            if st.zoomMode == "punch" {
                if i > 0 && jump { level = 1 - level }
                var z = 1 + za * level
                if isHot { z = 1 + za * (level > 0 ? 1.35 : 0.6) }
                clips[i].zoomStart = (z * 1000).rounded() / 1000; clips[i].zoomEnd = clips[i].zoomStart
            } else if st.zoomMode == "subtle" {
                if c.label == "split" || (jump && i > 0) { level = 1 - level }
                var z = 1 + za * level
                if isHot { z = 1 + za }
                clips[i].zoomStart = (z * 1000).rounded() / 1000; clips[i].zoomEnd = clips[i].zoomStart
            } else {
                let amt = isHot ? za : za * 0.35
                let prevEnd = (i > 0 && c.label == "split") ? clips[i - 1].zoomEnd : 1.0
                clips[i].zoomStart = (prevEnd * 1000).rounded() / 1000
                clips[i].zoomEnd = (min(prevEnd + amt, 1 + za * 1.6) * 1000).rounded() / 1000
            }
        }
        for i in clips.indices where clips[i].label == "teaser" {
            clips[i].zoomStart = ((1 + max(0.1, za)) * 1000).rounded() / 1000; clips[i].zoomEnd = clips[i].zoomStart
        }
    }

    static func assignTransitions(_ tr: Transcript, _ plan: EditPlan, _ clips: inout [Clip], _ st: StylePreset) {
        var secOf: [Int: String] = [:]
        for (name, ids) in plan.structure { for sid in ids { secOf[sid] = name } }
        guard clips.count > 1 else { return }
        for i in 1..<clips.count {
            let p = clips[i - 1], c = clips[i]
            if c.label == "split" || abs(p.srcOut - c.srcIn) < 1e-3 { continue }
            let boundary = secOf[p.sentenceId ?? -1] != secOf[c.sentenceId ?? -1]
            if !boundary { continue }
            if st.transitions == "dissolve_sections" {
                let lastW = tr.words.filter { p.srcIn <= $0.start && $0.end <= p.srcOut + 1e-3 }.map(\.end).max() ?? p.srcOut
                let firstW = tr.words.filter { c.srcIn - 1e-3 <= $0.start && $0.end <= c.srcOut }.map(\.start).min() ?? c.srcIn
                let room = (p.srcOut - lastW) + (firstW - c.srcIn) - 0.05
                let T = (min(0.4, room) * 1000).rounded() / 1000
                if T >= 0.15 { clips[i].transitionIn = "dissolve"; clips[i].transitionDur = T }
            }
            if st.sfx { clips[i].sfx = "whoosh" }
        }
    }

    static func buildCaptions(_ tr: Transcript, _ tl: Timeline, _ plan: EditPlan, _ removed: Set<Int>, style: String, sidOf: [Int: Int]) -> [CaptionEvent] {
        let starts = tl.clipOutStarts()
        var display: [Int: String] = [:]
        if !plan.params.textFixes.isEmpty {
            var bySid: [Int: [Int]] = [:]
            for (i, sid) in sidOf where !removed.contains(i) { bySid[sid, default: []].append(i) }
            for (sidS, newText) in plan.params.textFixes {
                guard let sid = Int(sidS) else { continue }
                let idx = (bySid[sid] ?? []).sorted()
                let toks = newText.split(separator: " ").map(String.init)
                guard !idx.isEmpty, !toks.isEmpty else { continue }
                var groups = [[String]](repeating: [], count: idx.count)
                for (k, tok) in toks.enumerated() { groups[min(idx.count - 1, k * idx.count / toks.count)].append(tok) }
                for (i, g) in zip(idx, groups) { display[i] = g.joined(separator: " ") }
            }
        }
        struct SeqW { var i: Int; var text: String; var outStart: Double; var outEnd: Double; var sid: Int?; var teaser: Bool }
        var seq: [SeqW] = []
        for (c, o) in zip(tl.clips, starts) {
            for i in wordsInClip(tr, c, removed) {
                let w = tr.words[i]
                if display[i] == "" { continue }
                seq.append(SeqW(i: i, text: display[i] ?? w.text, outStart: ((o + w.start - c.srcIn) * 1000).rounded() / 1000,
                                outEnd: ((o + w.end - c.srcIn) * 1000).rounded() / 1000, sid: sidOf[i] ?? c.sentenceId, teaser: c.label == "teaser"))
            }
        }
        let limits: [String: (Int, Int)] = ["moderna": (3, 16), "karaoke": (3, 18), "classica": (9, 40), "elegante": (6, 30), "minima": (2, 14), "diario": (2, 18)]
        let (maxW, maxC) = limits[style] ?? CaptionRenderer.templates[style]?.limits ?? (6, 30)
        var events: [[SeqW]] = []
        var cur: [SeqW] = []
        for w in seq {
            if let last = cur.last {
                let chars = cur.reduce(0) { $0 + $1.text.count + 1 } + w.text.count
                let gap = w.outStart - last.outEnd
                if cur.count >= maxW || chars > maxC || gap > 0.35 || w.sid != last.sid || w.teaser != last.teaser { events.append(cur); cur = [] }
            }
            cur.append(w)
            if TextUtil.endsWithAny(w.text, [".", "?", "!", "…"]) || ((["moderna", "karaoke", "elegante", "minima", "diario"].contains(style) || (CaptionRenderer.templates[style]?.limits.0 ?? 9) <= 5) && w.text.hasSuffix(",")) {
                events.append(cur); cur = []
            }
        }
        if !cur.isEmpty { events.append(cur) }
        var out: [CaptionEvent] = []
        for (n, ev) in events.enumerated() {
            let start = ev[0].outStart
            var end = ev.last!.outEnd + 0.15
            if end - start < 0.6 { end = start + 0.6 }
            if n + 1 < events.count { end = min(end, events[n + 1][0].outStart - 0.02) }
            out.append(CaptionEvent(outStart: start, outEnd: max(end, start + 0.2), text: ev.map(\.text).joined(separator: " "),
                                    words: ev.map { CaptionWord(text: $0.text, outStart: $0.outStart, outEnd: $0.outEnd) },
                                    emphasis: plan.highlightIds.contains(ev[0].sid ?? -1) || ev[0].teaser,
                                    wi: ev[0].teaser ? 100000 + ev[0].i : ev[0].i))
        }
        let edits = plan.params.captionEdits
        if !edits.isEmpty {
            var kept: [CaptionEvent] = []
            for var e in out {
                guard let new = edits[String(e.wi)] else { kept.append(e); continue }
                if new.trimmingCharacters(in: .whitespaces).isEmpty { continue }
                let toks = new.split(separator: " ").map(String.init)
                let n = max(1, e.words.count)
                var groups = [[String]](repeating: [], count: n)
                for (k, tok) in toks.enumerated() { groups[min(n - 1, k * n / toks.count)].append(tok) }
                for k in e.words.indices { e.words[k].text = groups[k].joined(separator: " ") }
                e.words = e.words.filter { !$0.text.isEmpty }
                e.text = new
                kept.append(e)
            }
            out = kept
        }
        return out
    }

    static func shiftCaptions(_ caps: [CaptionEvent], _ shift: Double) -> [CaptionEvent] {
        guard abs(shift) > 1e-4 else { return caps }
        return caps.map { e in
            var e = e
            e.outStart = max(0, e.outStart + shift); e.outEnd = max(e.outStart + 0.2, e.outEnd + shift)
            for k in e.words.indices { e.words[k].outStart = max(0, e.words[k].outStart + shift); e.words[k].outEnd = max(0, e.words[k].outEnd + shift) }
            return e
        }
    }

    static func removedWordSet(_ plan: EditPlan) -> Set<Int> {
        Set(plan.decisions.filter { $0.action == "remove_filler" || $0.action == "remove_range" }.compactMap(\.wordIndex))
    }

    static func cropRect(_ tl: Timeline, _ c: Clip) -> CropRect {
        var cr = tl.crop
        let W0 = Double(tl.sourceWidth), H0 = Double(tl.sourceHeight)
        if let fx = c.focusX, cr.w < W0 { cr.x = max(0, min(W0 - cr.w, fx * W0 - cr.w / 2)).rounded(.down) }
        if let fy = c.focusY, cr.h < H0 { cr.y = max(0, min(H0 - cr.h, fy * H0 - cr.h * 0.45)).rounded(.down) }
        return cr
    }

    /// topo e base do rosto (0..1) no quadro de saída
    /// faixa no topo: calcula quanto o vídeo precisa descer em cada imagem para nenhuma parte da faixa (nem o degradê)
    /// ficar na frente do rosto. Usa o ponto mais alto da cabeça (testa + margem para o cabelo) durante a imagem.
    static func bandPush(_ tl: inout Timeline, vision: VisionData?) {
        guard tl.brollLayout == "topo", !tl.broll.isEmpty else { return }
        let band = tl.brollBand, gap = 0.02
        let starts = tl.clipOutStarts()
        for k in tl.broll.indices {
            let b = tl.broll[k]
            var tops: [Double] = []
            if let vision {
                for (c, o) in zip(tl.clips, starts) {
                    let a = max(b.outStart, o), e = min(b.outEnd, o + c.duration)
                    guard a < e else { continue }
                    let z = max(c.zoomStart, c.zoomEnd)
                    for f in vision.window(c.srcIn + (a - o), c.srcIn + (e - o)) {
                        if let face = f.face { let (t0, t1) = faceOutBox(tl, c, face, z: z); tops.append(t0 - 0.35 * (t1 - t0)) }
                    }
                }
            }
            // sem rosto detectado: supõe a cabeça no lugar comum de selfie
            let head = tops.isEmpty ? 0.22 : tops.min()!
            let need = band + gap - head
            tl.broll[k].push = need > 0.005 ? (min(0.42, need) * 1000).rounded() / 1000 : nil
        }
    }

    static func faceOutBox(_ tl: Timeline, _ c: Clip, _ face: [Double], z: Double) -> (Double, Double) {
        let cr = cropRect(tl, c)
        let H0 = Double(tl.sourceHeight)
        let fy = (face[1] * H0 - cr.y) / cr.h
        let fh = face[3] * H0 / cr.h
        if z > 1.0005 {
            let focus = ((c.focusY ?? 0.5) * H0 - cr.y) / cr.h
            let y0 = max(0, min(z - 1, focus * z - tl.faceY))
            let cy = fy * z - y0
            return (cy - fh * z / 2, cy + fh * z / 2)
        }
        return (fy - fh / 2, fy + fh / 2)
    }

    /// retângulo do rosto no quadro de saída (x0, y0, x1, y1), porte de logo.face_rect_out
    static func faceRectOut(_ tl: Timeline, _ c: Clip, _ face: [Double], z: Double) -> (Double, Double, Double, Double) {
        let cr = cropRect(tl, c)
        let W0 = Double(tl.sourceWidth), H0 = Double(tl.sourceHeight)
        var fx = (face[0] * W0 - cr.x) / cr.w, fw = face[2] * W0 / cr.w
        var fy = (face[1] * H0 - cr.y) / cr.h, fh = face[3] * H0 / cr.h
        if z > 1.0005 {
            let focx = ((c.focusX ?? 0.5) * W0 - cr.x) / cr.w
            let focy = ((c.focusY ?? 0.5) * H0 - cr.y) / cr.h
            let x0 = max(0, min(z - 1, focx * z - 0.5)), y0 = max(0, min(z - 1, focy * z - tl.faceY))
            fx = fx * z - x0; fy = fy * z - y0; fw *= z; fh *= z
        }
        return (fx - fw / 2, fy - fh / 2, fx + fw / 2, fy + fh / 2)
    }

    static func captionPosition(_ tl: Timeline, _ vision: VisionData) -> CaptionPos? {
        var tops: [Double] = [], bottoms: [Double] = []
        for c in tl.clips {
            let z = max(c.zoomStart, c.zoomEnd)
            for f in vision.window(c.srcIn, c.srcOut) {
                if let face = f.face { let (t, b) = faceOutBox(tl, c, face, z: z); tops.append(t); bottoms.append(b) }
            }
        }
        guard !bottoms.isEmpty else { return nil }
        func pct(_ arr: [Double], _ q: Double) -> Double {
            let s = arr.sorted(); let pos = q / 100 * Double(s.count - 1)
            let lo = Int(pos), hi = min(s.count - 1, lo + 1)
            return s[lo] + (s[hi] - s[lo]) * (pos - Double(lo))
        }
        let bottom = pct(bottoms, 90), top = pct(tops, 10)
        var p = CaptionPos()
        let below = bottom + 0.075
        if below <= 0.82 { p.y = max(0.70, below); p.align = "bottom"; return p }
        let above = top - 0.075
        if above >= 0.12 { p.y = above; p.align = "top"; return p }
        p.y = 0.82; p.align = "bottom"
        return p
    }

    static func build(_ tr: Transcript, _ an: Analysis, _ plan: EditPlan, vision: VisionData?, version: String) -> Timeline {
        let st = plan.style
        let params = plan.params
        let removed = removedWordSet(plan)
        let rngs = computeRanges(tr, an, plan.order, removed, st, params)
        var clips = rngs.map { Clip(srcIn: ($0.a * 1000).rounded() / 1000, srcOut: ($0.b * 1000).rounded() / 1000, sentenceId: $0.sid) }
        var teaser: Clip? = nil
        if let tsid = plan.teaserSid, let snt = an.sentences.first(where: { $0.id == tsid }) {
            var idx = snt.wordIdx.filter { !removed.contains($0) }
            if let r = params.hookRange, r.count == 2, r[0] >= 0, r[1] < tr.words.count, r[0] <= r[1] {
                let sub = Array(r[0]...r[1]).filter { !removed.contains($0) }
                if !sub.isEmpty { idx = sub }
            }
            if let f = idx.first, let l = idx.last {
                let W = tr.words
                let a = max(W[f].start - st.padPre, f > 0 ? W[f - 1].end + 0.02 : 0, 0)
                let b = min(W[l].end + 0.22, l + 1 < W.count ? W[l + 1].start - 0.02 : W[l].end + 0.22)
                teaser = Clip(srcIn: (min(a, W[f].start) * 1000).rounded() / 1000, srcOut: (max(b, W[l].end) * 1000).rounded() / 1000, sentenceId: snt.id, label: "teaser")
            }
        }
        if params.cutMode == "tudo" {
            // montagem do dia: o vídeo já vem montado; nada é cortado
            // só sai o que você excluiu na timeline
            var keep: [(Double, Double)] = [(0, tr.duration)]
            for r in (params.dropRanges + params.cutGaps).filter({ $0.count == 2 && $0[1] > $0[0] }) {
                keep = keep.flatMap { k -> [(Double, Double)] in
                    if r[1] <= k.0 || r[0] >= k.1 { return [k] }
                    return [(k.0, r[0]), (r[1], k.1)].filter { $0.1 - $0.0 > 0.1 }
                }
            }
            clips = keep.map { Clip(srcIn: ($0.0 * 1000).rounded() / 1000, srcOut: ($0.1 * 1000).rounded() / 1000, sentenceId: an.sentences.first?.id) }
            teaser = nil
        } else {
            clips = splitLongClips(tr, clips, maxStatic: st.maxStatic, removed: removed)
        }
        if let t = teaser { clips.insert(t, at: 0) }
        assignTransitions(tr, plan, &clips, st)
        assignVisuals(tr, an, plan, &clips, st)
        if params.cutMode == "tudo" { for i in clips.indices { clips[i].zoomStart = 1; clips[i].zoomEnd = 1; clips[i].sfx = nil } }

        let (tw, th) = params.aspect.size
        var tl = Timeline(sourceWidth: an.visual.width, sourceHeight: an.visual.height, width: tw, height: th, fps: an.visual.fps,
                          clips: clips, captionStyle: st.captions, version: version)
        tl.crop = computeCrop(srcW: an.visual.width, srcH: an.visual.height, aspect: params.aspect, cropX: params.cropX)
        tl.brollLayout = params.brollLayout
        if params.brollLayout == "topo" { tl.faceY = 0.58 }
        tl.grade = computeGrade(an, params, st)
        // volume da voz: mais alto/baixo de verdade (o volume final acompanha) e em relação à trilha e aos efeitos
        tl.audio = AudioSettings(lufs: min(-8, params.loudnessLufs + params.voiceGainDb), truePeak: -1.5, voiceGain: params.voiceGainDb, eq: params.eqBands, denoise: params.denoise,
                                 music: params.musicPath ?? (params.music ? "auto:\(params.style)" : nil), musicDb: params.musicLevelDb)
        if let vision, params.faceTracking {
            for i in tl.clips.indices {
                if let f = vision.faceFocus(tl.clips[i].srcIn, tl.clips[i].srcOut) {
                    tl.clips[i].focusX = (f.0 * 10000).rounded() / 10000; tl.clips[i].focusY = (f.1 * 10000).rounded() / 10000
                }
            }
        }
        if params.brollLayout == "topo" {
            // a faixa desce até a testa: as imagens ficam em cima e o rosto continua visível
            var tops: [Double] = []
            if let vision {
                for c in tl.clips { let z = max(c.zoomStart, c.zoomEnd); for f in vision.window(c.srcIn, c.srcOut) { if let face = f.face { tops.append(faceOutBox(tl, c, face, z: z).0) } } }
            }
            let top = tops.isEmpty ? 0.40 : tops.sorted()[tops.count / 5]
            _ = top
            tl.brollBand = 0.40          // o vídeo desce quando a faixa aparece (bandPush), então a faixa tem altura fixa
        }
        if params.captions {
            tl.captions = shiftCaptions(buildCaptions(tr, tl, plan, removed, style: st.captions, sidOf: wordSentenceMap(an)), params.captionShift)
            if params.captionEmojis || params.captionKeywords {
                CaptionExtras.apply(&tl.captions, keywords: an.keywords, emojis: params.captionEmojis, keys: params.captionKeywords)
            }
            var pos = CaptionPos()
            if let vision, params.faceTracking, let p = captionPosition(tl, vision) { pos = p }
            if params.brollLayout == "topo" && pos.align == "top" { pos.y = 0.80; pos.align = "bottom" }
            if st.captions == "diario" { pos.y = 0.78; pos.align = "bottom" }      // pequena, na altura das mãos   // em cima fica a faixa de imagens
            pos.offset = params.captionOffset; pos.scale = params.captionScale; pos.highlight = params.captionHighlight
            pos.font = params.captionFont; pos.color = params.captionColor; pos.textCase = params.captionCase
            pos.keyColor = params.captionKeyColor
            pos.boxColor = params.captionBoxColor
            tl.captionPos = pos
        }
        return tl
    }
}
