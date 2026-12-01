import Foundation

/// Edição ao vivo: as mudanças feitas na tela são aplicadas direto na timeline que está tocando no player,
/// sem renderizar. O vídeo final só é gerado quando você toca em "Salvar vídeo".
extension Timeline {
    /// tira o trecho [a, b] do vídeo editado: divide os trechos, junta o resto e puxa legendas, mídias e efeitos
    mutating func removeOut(_ a: Double, _ b: Double) {
        guard b - a > 0.03 else { return }
        let starts = clipOutStarts()
        var out: [Clip] = []
        for (c, o) in zip(clips, starts) {
            let e = o + c.duration
            if e <= a + 1e-4 || o >= b - 1e-4 { out.append(c); continue }
            if o < a - 0.03 { var l = c; l.srcOut = c.srcIn + (a - o); out.append(l) }
            if e > b + 0.03 {
                var r = c; r.srcIn = c.srcIn + (b - o)
                if o < a - 0.03 { r.transitionIn = "cut"; r.transitionDur = 0 }
                out.append(r)
            }
        }
        if !out.isEmpty && out[0].transitionIn == "dissolve" { out[0].transitionIn = "cut"; out[0].transitionDur = 0 }
        clips = out
        let d = b - a
        func shift(_ t: Double) -> Double { t >= b ? t - d : t }
        captions = captions.compactMap { ev in
            if ev.outStart >= a - 1e-3 && ev.outEnd <= b + 1e-3 { return nil }
            var e = ev
            e.words = ev.words.filter { !($0.outStart >= a - 1e-3 && $0.outEnd <= b + 1e-3) }.map { w in
                var w = w
                w.outStart = w.outStart >= a && w.outStart < b ? a : shift(w.outStart)
                w.outEnd = w.outEnd > a && w.outEnd <= b ? a : shift(w.outEnd)
                if w.outEnd < w.outStart { w.outEnd = w.outStart }
                return w
            }
            e.outStart = ev.outStart >= a && ev.outStart < b ? a : shift(ev.outStart)
            e.outEnd = ev.outEnd > a && ev.outEnd <= b ? a : shift(ev.outEnd)
            return e.outEnd - e.outStart > 0.05 ? e : nil
        }
        broll = broll.compactMap { bi in
            if bi.outStart >= a - 1e-3 && bi.outEnd <= b + 1e-3 { return nil }
            var x = bi
            if bi.outStart >= a && bi.outStart < b { x.srcIn += b - bi.outStart; x.outStart = a } else { x.outStart = shift(bi.outStart) }
            x.outEnd = bi.outEnd > a && bi.outEnd <= b ? a : shift(bi.outEnd)
            return x.outEnd - x.outStart > 0.3 ? x : nil
        }
        sfx = sfx.filter { !($0.t >= a && $0.t < b) }.map { var s = $0; s.t = shift(s.t); return s }
    }

    /// corrige ou apaga o texto de uma legenda (palavras redistribuídas no tempo dela)
    mutating func setCaption(wi: Int, text: String) {
        guard let k = captions.firstIndex(where: { $0.wi == wi }) else { return }
        let t = text.trimmingCharacters(in: .whitespaces)
        if t.isEmpty { captions.remove(at: k); return }
        var ev = captions[k]
        let parts = t.split(separator: " ").map(String.init)
        let span = max(0.05, ev.outEnd - ev.outStart)
        let chars = Double(parts.reduce(0) { $0 + $1.count })
        var x = ev.outStart
        ev.words = parts.map { p in
            let d = span * Double(p.count) / max(chars, 1)
            defer { x += d }
            return CaptionWord(text: p, outStart: x, outEnd: x + d)
        }
        ev.text = t
        captions[k] = ev
    }

    /// muda mídia de lugar ou de duração (mantém as mídias em ordem, sem se sobrepor)
    mutating func moveBrollItem(file: String, from oldStart: Double, to a: Double, end e: Double) {
        guard let k = broll.firstIndex(where: { $0.file == file && abs($0.outStart - oldStart) < 0.05 }) else { return }
        var b = broll.remove(at: k)
        b.outStart = max(0, a); b.outEnd = min(duration, max(b.outStart + 0.5, e))
        broll.removeAll { $0.outStart < b.outEnd - 0.05 && b.outStart < $0.outEnd - 0.05 }
        broll.append(b)
        broll.sort { $0.outStart < $1.outStart }
    }

    mutating func removeBrollItem(file: String, at start: Double) {
        broll.removeAll { $0.file == file && abs($0.outStart - start) < 0.05 }
    }
}
